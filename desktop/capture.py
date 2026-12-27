"""Capture only on a command from MyShot. The test mode uses an in-memory picture."""
import sys
from pathlib import Path
import time
import tkinter as tk
from tkinter import filedialog, messagebox
from PIL import Image, ImageEnhance, ImageTk
from drawing import Stitcher, bounds, check_size
from editor import Editor, BAR, BLUE, TEXT, button, save_name
import system_io


def select(root, frame, mode):
    sw, sh = root.winfo_screenwidth(), root.winfo_screenheight()
    view = frame.resize((sw, sh), Image.Resampling.BILINEAR) if frame.size != (sw, sh) else frame
    overlay = tk.Toplevel(root)
    overlay.overrideredirect(True)
    overlay.geometry(f'{sw}x{sh}+0+0')
    overlay.attributes('-topmost', True)
    canvas = tk.Canvas(overlay, bg='#15202b', highlightthickness=0, cursor='crosshair')
    canvas.pack(fill='both', expand=True)
    photo = ImageTk.PhotoImage(ImageEnhance.Brightness(view).enhance(.62), master=root)
    canvas.create_image(0, 0, image=photo, anchor='nw')
    canvas.create_rectangle(sw//2-200, 18, sw//2+200, 55, fill='#17263e', outline='')
    tip = '拖动框选区域，Esc 取消'
    if mode == 'scroll':
        tip = '框选滚动内容，避开顶部和底部固定栏'
    if mode == 'gif':
        tip = '框选录制区域，点击开始后才会录制'
    canvas.create_text(sw//2, 36, text=tip, fill='white', font=('TkDefaultFont', 12))
    area, anchor, patch = [], None, None

    def down(e):
        nonlocal anchor
        anchor = e.x, e.y
    def draw(e):
        nonlocal patch
        if anchor is None:
            return
        a, b, x, y = bounds(anchor, (max(0, min(sw, e.x)), max(0, min(sh, e.y))))
        canvas.delete('rect')
        if a == x or b == y:
            return
        patch = ImageTk.PhotoImage(view.crop((a,b,x,y)), master=root)
        canvas.create_image(a,b,image=patch,anchor='nw',tags='rect')
        canvas.create_rectangle(a,b,x,y,outline='#39adff',width=2,tags='rect')
        label = f'{round((x-a)*frame.width/sw)} × {round((y-b)*frame.height/sh)} px'
        canvas.create_text(a+4, max(12,b-12), anchor='w', fill='white', text=label, tags='rect')
    def finish(e):
        if anchor is None:
            return
        a, b, x, y = bounds(anchor, (max(0,min(sw,e.x)), max(0,min(sh,e.y))))
        if x-a >= 4 and y-b >= 4:
            area.extend((round(a*frame.width/sw), round(b*frame.height/sh),
                         round(x*frame.width/sw), round(y*frame.height/sh)))
            overlay.destroy()
    canvas.bind('<Button-1>', down)
    canvas.bind('<B1-Motion>', draw)
    canvas.bind('<ButtonRelease-1>', finish)
    overlay.bind('<Escape>', lambda _: overlay.destroy())
    overlay.bind('<Button-3>', lambda _: overlay.destroy())
    overlay.after_idle(canvas.focus_force)
    root.wait_window(overlay)
    if not area:
        raise InterruptedError('已取消')
    return tuple(area)


def capture_range(box, size):
    image = system_io.grab()
    if image.size != size:
        raise ValueError('屏幕尺寸已改变，请重新框选。')
    return image.crop(box)


def preview(root, first, box, size, gif):
    panel = tk.Toplevel(root)
    panel.title('MyShot · GIF' if gif else 'MyShot · 长截图')
    panel.attributes('-topmost', True)
    panel.configure(bg=BAR)
    sw, sh = root.winfo_screenwidth(), root.winfo_screenheight()
    width = min(350, sw-24)
    x = round(box[2]*sw/size[0]) + 14
    if x + width > sw - 8:
        x = max(0, round(box[0]*sw/size[0])-width-14)
    y = min(sh-515, max(30, round(box[1]*sh/size[1])))
    panel.geometry(f'{width}x440+{x}+{max(32,y)}')
    label = tk.Label(panel, bg='#dfe5ed')
    label.pack(fill='both', expand=True, padx=12, pady=10)
    info = tk.StringVar()
    tk.Label(panel, textvariable=info, bg=BAR, fg=TEXT, wraplength=width-22).pack(pady=3)
    toolbar = tk.Frame(panel, bg=BAR)
    toolbar.pack(pady=6)
    assembled = Stitcher(first)
    result = []

    def show():
        pic = assembled.image.copy()
        pic.thumbnail((width-24, 305))
        label.photo = ImageTk.PhotoImage(pic, master=root)
        label.config(image=label.photo)
        info.set('最长 10 秒，最多 80 帧。录制时本窗口隐藏。' if gif else
                 f'{assembled.image.width} × {assembled.image.height} px   +{assembled.image.height-first.height} px\n向下滚动一段，保留部分重叠内容，再点「继续截取」。')
    def next_part():
        panel.withdraw()
        panel.update_idletasks()
        try:
            time.sleep(.18)
            added = assembled.add(capture_range(box, size))
            show()
            if not added:
                info.set('画面没有变化，请向下滚动再试。')
        except InterruptedError:
            info.set('已取消这次截取。')
        except Exception as exc:
            info.set(str(exc))
        finally:
            panel.deiconify()
    def finish():
        result.append(assembled.image)
        panel.destroy()
    def record():
        path = filedialog.asksaveasfilename(parent=panel, initialfile=save_name()+'.gif', defaultextension='.gif',
                                           filetypes=[('GIF', '*.gif')])
        if not path:
            return
        if Path(path).suffix.lower() != '.gif':
            info.set('请输入 .gif 文件名。')
            return
        panel.withdraw()
        panel.update_idletasks()
        try:
            time.sleep(.3)
            frames, stamps = [], []
            start = time.monotonic()
            while len(frames) < 80 and time.monotonic()-start < 10:
                stamp = time.monotonic()
                frame = capture_range(box, size)
                frame.thumbnail((1000, 800))
                frames.append(frame.quantize(colors=200))
                stamps.append(stamp)
                time.sleep(max(0, .125-(time.monotonic()-stamp)))
            stamps.append(time.monotonic())
            duration = [max(10, round((b-a)*1000)) for a,b in zip(stamps, stamps[1:])]
            frames[0].save(path, format='GIF', save_all=True, append_images=frames[1:], loop=0, duration=duration, optimize=False)
            panel.destroy()
            messagebox.showinfo('MyShot', 'GIF 已保存。', parent=root)
        except Exception as exc:
            panel.deiconify()
            info.set(str(exc))
    if gif:
        button(toolbar, '开始录制 10 秒…', record, primary=True)
    else:
        button(toolbar, '继续截取', next_part, primary=True)
        button(toolbar, '完成并标注', finish)
    button(toolbar, '取消', panel.destroy)
    panel.bind('<Escape>', lambda _: panel.destroy())
    show()
    root.wait_window(panel)
    return result[0] if result else None


def start(root, mode, delay):
    if mode == 'file':
        path = filedialog.askopenfilename(parent=root, filetypes=[('图片', '*.png *.jpg *.jpeg *.bmp *.tif *.tiff *.webp *.gif'), ('全部文件', '*')])
        return system_io.open_image(path) if path else None
    if mode == 'paste':
        return system_io.clipboard_image()
    if mode == 'gif' and system_io.WAYLAND:
        raise ValueError('连续录制需要 X11。Wayland 下可以用系统截图门户进行单次截图。')
    if mode not in ('area', 'full', 'scroll', 'gif') or delay not in (0,3,5):
        raise ValueError('不支持的截图模式。')
    time.sleep(delay+.18)
    frame = system_io.grab()
    check_size(*frame.size)
    if mode == 'full':
        return frame
    box = select(root, frame, mode)
    picture = frame.crop(box)
    if mode == 'area':
        return picture
    return preview(root, picture, box, frame.size, mode == 'gif')


def main(args):
    system_io.set_dpi()
    root = tk.Tk(className='MyShot')
    root.withdraw()
    root.title('MyShot')
    if args == ['--self-test']:
        from selftest import smoke
        smoke(root)
        return 0
    try:
        if len(args) != 2:
            return 2
        picture = start(root, args[0], int(args[1]))
        if picture:
            Editor(root, picture)
            root.mainloop()
        else:
            root.destroy()
    except InterruptedError:
        root.destroy()
    except Exception as exc:
        messagebox.showerror('MyShot', str(exc), parent=root)
        root.destroy()
    return 0


if __name__ == '__main__':
    raise SystemExit(main(sys.argv[1:]))
