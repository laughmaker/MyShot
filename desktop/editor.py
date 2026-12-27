"""Interactive markup in image coordinates, with a separate, scaled preview."""
from datetime import datetime
from pathlib import Path
import tkinter as tk
from tkinter import filedialog, messagebox
from PIL import Image, ImageTk

from drawing import Drawing
import system_io

BG, BAR, TEXT, BLUE = '#e5eaf2', '#f9fbfe', '#202d40', '#135fc1'
TOOLS = [('rect', '矩形'), ('ellipse', '椭圆'), ('arrow', '箭头'), ('pen', '画笔'),
         ('mosaic', '马赛克'), ('text', '文字'), ('step', '序号 8')]


def button(parent, label, command, *, primary=False):
    btn = tk.Button(parent, text=label, command=command, relief='flat', borderwidth=0,
                    padx=9, pady=6, cursor='hand2', bg=BLUE if primary else BAR,
                    fg='white' if primary else TEXT, activebackground='#d2e3fc', activeforeground=TEXT)
    btn.pack(side='left', padx=2, pady=3)
    return btn


def save_name():
    return 'MyShot-' + datetime.now().strftime('%Y%m%d-%H%M%S')


def export(image, path):
    ext = Path(path).suffix.lower()
    if ext not in ('.jpg', '.jpeg', '.png'):
        raise ValueError('请输入 PNG 或 JPG 文件名。')
    image.save(path, quality=95)


class Editor:
    def __init__(self, root, image):
        self.root, self.doc = root, Drawing(image)
        root.title('MyShot  ·  标注')
        root.minsize(590, 345)
        sw, sh = root.winfo_screenwidth(), root.winfo_screenheight()
        root.geometry(f'{min(sw - 40, max(805, min(image.width + 52, 1280)))}x{min(sh - 100, max(490, min(image.height+172, 940)))}')
        root.configure(bg=BAR)
        self.color, self.width, self.tool = '#e33745', 3, 'rect'
        self.field, self.photo, self.field_id = None, None, None
        self.dragging, self.zoom, self.fit = False, 1.0, True
        self.offset = (0, 0)
        self.status = tk.StringVar()
        tb = tk.Frame(root, bg=BAR)
        tb.pack(fill='x', padx=7)
        self.tools = {id: button(tb, title, lambda t=id: self.choose(t)) for id, title in TOOLS}
        button(tb, '撤销', self.undo)
        button(tb, '重做', lambda: self.undo(True))
        opts = tk.Frame(root, bg=BAR)
        opts.pack(fill='x', padx=7)
        self.colors = {}
        for c in ('#e33745', '#0965c7', '#088354', '#ef9b15', '#202d40'):
            self.colors[c] = button(opts, '●', lambda color=c: self.style(color))
            self.colors[c].configure(fg=c, padx=5, activeforeground=c)
        self.thick = button(opts, '线宽 3', lambda: self.style(self.color, {3: 5, 5: 1, 1: 3}[self.width]))
        self.zoom_btn = button(opts, '原大', self.resize)
        button(opts, '识字', self.ocr)
        button(opts, '置顶贴图', self.pin)
        button(opts, '保存', self.save)
        button(opts, '复制', self.copy, primary=True)
        tk.Label(root, bg=BAR, fg='#475975', anchor='w', textvariable=self.status, padx=12, pady=6).pack(side='bottom', fill='x')
        body = tk.Frame(root, bg=BG)
        body.pack(expand=True, fill='both')
        self.canvas = c = tk.Canvas(body, bg=BG, highlightthickness=0, cursor='crosshair', takefocus=True)
        ybar = tk.Scrollbar(body, orient='vertical', command=c.yview)
        xbar = tk.Scrollbar(body, orient='horizontal', command=c.xview)
        c.config(xscrollcommand=xbar.set, yscrollcommand=ybar.set)
        ybar.pack(side='right', fill='y')
        xbar.pack(side='bottom', fill='x')
        c.pack(fill='both', expand=True)
        c.bind('<Configure>', lambda _: self.paint())
        c.bind('<ButtonPress-1>', self.down)
        c.bind('<B1-Motion>', self.move)
        c.bind('<ButtonRelease-1>', self.up)
        c.bind('<MouseWheel>', lambda e: c.yview_scroll(-1 if e.delta > 0 else 1, 'units'))
        c.bind('<Button-4>', lambda _: c.yview_scroll(-1, 'units'))
        c.bind('<Button-5>', lambda _: c.yview_scroll(1, 'units'))
        c.bind('<Motion>', self.cursor)
        root.bind('<Escape>', self.escape)
        root.bind('<Return>', self.enter)
        root.bind('<Control-s>', lambda _: self.save())
        root.bind('<Control-c>', lambda _: None if self.field else self.copy())
        root.bind('<Control-z>', lambda _: self.undo())
        root.bind('<Control-y>', lambda _: self.undo(True))
        root.bind('8', lambda _: None if self.field else self.choose('step'))
        root.protocol('WM_DELETE_WINDOW', root.destroy)
        self.choose('rect')
        self.style(self.color)
        root.deiconify()
        root.lift()
        c.focus_set()

    def cursor(self, e):
        p = self.point(e)
        hit = any(mark.hits(p, self.doc.base.size) for mark in self.doc.marks)
        self.canvas.config(cursor='hand2' if hit else 'crosshair')

    def point(self, event):
        c = self.canvas
        return tuple(max(0, min(limit-1, round((v-o)/self.zoom))) for v, o, limit in
                     zip((c.canvasx(event.x), c.canvasy(event.y)), self.offset, self.doc.base.size))

    def choose(self, tool):
        self.commit()
        self.tool = tool
        for key, b in self.tools.items():
            b.configure(bg='#dbeaff' if key == tool else BAR, fg=BLUE if key == tool else TEXT)
        self.status.set(f'{self.doc.base.width} × {self.doc.base.height} px     拖动已有序号后继续输入。回车复制，Ctrl + S 保存。')

    def style(self, color, width=None):
        self.color, self.width = color, width or self.width
        self.thick.config(text=f'线宽 {self.width}')
        for col, b in self.colors.items():
            b.config(text='◉' if col == color else '●')
        if self.field:
            self.doc.update(width=self.width, color=color)
            self.field.config(fg=color)
            self.paint()

    def resize(self):
        self.fit = not self.fit
        self.zoom_btn.config(text='适应' if not self.fit else '原大')
        self.paint()

    def paint(self):
        c, base = self.canvas, self.doc.base
        width, height = max(1, c.winfo_width()), max(1, c.winfo_height())
        self.zoom = min(1, width/base.width, height/base.height) if self.fit else 1
        w, h = max(1, round(base.width*self.zoom)), max(1, round(base.height*self.zoom))
        self.offset = max(0, (width-w)//2), max(0, (height-h)//2)
        im = self.doc.render()
        if im.size != (w, h):
            im = im.resize((w, h), Image.Resampling.BILINEAR)
        self.photo = ImageTk.PhotoImage(im, master=self.root)
        c.delete('picture')
        c.create_image(*self.offset, anchor='nw', image=self.photo, tags='picture')
        c.tag_lower('picture')
        c.configure(scrollregion=(0, 0, max(width, w), max(height, h)))
        if self.field:
            self.place_field()

    def place_field(self):
        c, mark = self.canvas, self.doc.active
        a, b, _, _ = mark.caption(self.doc.base.size)
        x, y = self.offset[0]+a*self.zoom, self.offset[1]+b*self.zoom
        size = min(max(142, self.field.winfo_reqwidth()), max(60, c.winfo_width()-8))
        left, right = c.canvasx(0)+2, c.canvasx(c.winfo_width())-4
        if mark.kind == 'step':
            # Leave the badge exposed so another drag does not land in the text field.
            centre = self.offset[0] + mark.points[0][0]*self.zoom
            gap = mark.radius*self.zoom + 8
            x = centre + gap if centre + gap + size <= right else centre - gap - size
        x = max(left, min(x, right-size))
        y = max(c.canvasy(0)+2, min(y, c.canvasy(c.winfo_height())-34))
        if self.field_id is None:
            self.field_id = c.create_window(x, y, anchor='nw', window=self.field, width=size)
        else:
            c.coords(self.field_id, x, y)

    def commit(self):
        if self.field:
            self.doc.update(text=self.field.get()[:500])
            self.canvas.delete(self.field_id)
            self.field.destroy()
            self.field = self.field_id = None
            self.canvas.focus_set()
        self.doc.finish()
        self.dragging = False

    def down(self, e):
        self.commit()
        self.canvas.focus_set()
        self.doc.begin(self.tool, self.point(e), self.color, self.width)
        self.dragging = True
        self.paint()

    def move(self, e):
        if self.dragging:
            self.doc.drag(self.point(e))
            self.paint()

    def up(self, e):
        if not self.dragging:
            return
        self.dragging = False
        self.doc.drag(self.point(e))
        mark = self.doc.active
        if mark.kind in ('step', 'text'):
            self.field = tk.Entry(self.canvas, fg=mark.color, bg='white', insertbackground=TEXT,
                                  font=('TkDefaultFont', 12), highlightthickness=2, highlightcolor=BLUE, relief='flat')
            self.field.insert(0, mark.text)
            self.field.icursor('end')
            self.field.xview_moveto(1.0)
            self.place_field()
            self.field.focus_set()
            self.status.set('输入说明，按回车确认。拖动序号可重新定位。')
        else:
            self.doc.finish()
        self.paint()

    def undo(self, redo=False):
        self.commit()
        self.doc.undo(redo)
        self.paint()

    def escape(self, _):
        if self.field:
            self.commit()
            self.paint()
        else:
            self.root.destroy()

    def enter(self, _):
        if self.field:
            self.commit()
            self.paint()
            self.status.set('已确认说明。再按回车复制。')
        else:
            self.copy()
        return 'break'

    def result(self):
        self.commit()
        self.paint()
        return self.doc.render()

    def save(self):
        picture = self.result()
        path = filedialog.asksaveasfilename(parent=self.root, initialfile=save_name()+'.png', defaultextension='.png',
                                            filetypes=[('PNG', '*.png'), ('JPEG', '*.jpg *.jpeg')])
        if path:
            try:
                export(picture, path)
                self.status.set('已保存到 ' + str(path))
            except Exception as exc:
                messagebox.showerror('保存失败', str(exc), parent=self.root)

    def copy(self):
        try:
            system_io.copy_image(self.result(), self.root.winfo_id())
            self.root.destroy()
        except Exception as exc:
            messagebox.showerror('无法复制，请先保存图片', str(exc), parent=self.root)

    def ocr(self):
        try:
            text = system_io.recognize(self.result())
        except Exception as exc:
            messagebox.showerror('本机文字识别', str(exc), parent=self.root)
            return
        win = tk.Toplevel(self.root)
        win.title('MyShot · 本机文字识别')
        area = tk.Text(win, width=58, height=14, wrap='word', padx=14, pady=12)
        area.pack(fill='both', expand=True)
        area.insert('1.0', text or '未发现文字。')
        area.focus_set()
        area.tag_add('sel', '1.0', 'end-1c')
        win.bind('<Escape>', lambda _: win.destroy())

    def pin(self):
        image = self.result()
        image.thumbnail((self.root.winfo_screenwidth()*3//4, self.root.winfo_screenheight()*3//4))
        pin = tk.Toplevel(self.root)
        pin.title('MyShot · 贴图')
        pin.attributes('-topmost', True)
        pin.overrideredirect(True)
        pin.geometry('+80+80')
        pin.photo = ImageTk.PhotoImage(image, master=pin)
        label = tk.Label(pin, image=pin.photo, bg=BLUE, bd=1, cursor='fleur')
        label.pack()
        def start(e):
            pin.anchor = e.x, e.y
        def drag(e):
            x, y = e.x_root-pin.anchor[0], e.y_root-pin.anchor[1]
            pin.geometry(f'+{max(0, x)}+{max(0, y)}')
        def close(_):
            pin.destroy()
            self.root.deiconify()
        label.bind('<Button-1>', start)
        label.bind('<B1-Motion>', drag)
        label.bind('<Double-1>', close)
        label.bind('<Button-3>', close)
        pin.bind('<Escape>', close)
        self.status.set('双击或右击贴图可关闭，拖动可移动。')
        self.root.withdraw()
        pin.lift()
        label.focus_force()
