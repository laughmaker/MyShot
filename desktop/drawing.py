"""Pure image operations shared by the Windows and Linux editors."""
from dataclasses import dataclass, replace
from functools import lru_cache
from math import atan2, cos, sin, hypot
import os
from pathlib import Path
from PIL import Image, ImageChops, ImageDraw, ImageFont, ImageStat

MAX_PIXELS = 48_000_000
MAX_SIDE = 32000


def check_size(w, h):
    if w <= 0 or h <= 0 or w * h > MAX_PIXELS or max(w, h) > MAX_SIDE:
        raise ValueError('图片过大或尺寸无效。请选取较小的区域。')


def bounds(start, end):
    x, y = start
    u, v = end
    return min(x, u), min(y, v), max(x, u), max(y, v)


@lru_cache(20)
def font(size):
    system = Path(os.environ.get('SystemRoot', 'C:/Windows')) / 'Fonts'
    for path in (system / 'msyh.ttc', system / 'segoeui.ttf',
                 Path('/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc'),
                 Path('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'),
                 Path('/System/Library/Fonts/PingFang.ttc'), Path('/System/Library/Fonts/Helvetica.ttc')):
        if path.is_file():
            return ImageFont.truetype(str(path), size)
    return ImageFont.load_default()


@dataclass(frozen=True)
class Mark:
    kind: str
    points: tuple
    color: str = '#ea3845'
    width: int = 3
    number: int = 0
    text: str = ''

    @property
    def radius(self):
        return 10 + 2 * self.width

    def caption(self, size):
        x, y = self.points[0]
        f = font(13 + self.width * 2)
        length = round(f.getlength(self.text or '说明')) + 10
        height = 22 + self.width * 2
        if self.kind == 'step':
            shift = self.radius + 9
            x += shift if x + shift + length <= size[0] else -(length + shift)
        x = max(0, min(x, size[0] - length))
        y = max(0, min(y - height // 2, size[1] - height))
        return x, y, x + length, y + height

    def hits(self, pos, size):
        x, y = self.points[0]
        if self.kind == 'step' and hypot(pos[0] - x, pos[1] - y) <= self.radius + 4:
            return True
        if self.kind in ('text', 'step') and self.text:
            a, b, c, d = self.caption(size)
            return a <= pos[0] <= c and b <= pos[1] <= d
        return False

    def paint(self, image):
        d = ImageDraw.Draw(image)
        x, y = self.points[0]
        u, v = self.points[-1]
        box = bounds((x, y), (u, v))
        w, color = self.width, self.color
        if self.kind == 'rect':
            d.rectangle(box, outline=color, width=w)
        elif self.kind == 'ellipse':
            d.ellipse(box, outline=color, width=w)
        elif self.kind == 'pen':
            if len(self.points) == 1:
                d.ellipse((x-w//2, y-w//2, x+w//2, y+w//2), fill=color)
            else:
                d.line(self.points, fill=color, width=w, joint='curve')
        elif self.kind == 'arrow':
            angle = atan2(v-y, u-x)
            length = min(hypot(v-y, u-x), 9 + w*4)
            triangle = [(u, v)] + [(u - length*cos(angle+a), v - length*sin(angle+a)) for a in (-.42, .42)]
            d.line((x, y, u, v), fill=color, width=w)
            d.polygon(triangle, fill=color)
        elif self.kind == 'mosaic':
            area = image.crop((box[0], box[1], box[2]+1, box[3]+1))
            unit = w * 4
            tiny = area.resize((max(1, area.width//unit), max(1, area.height//unit)), Image.Resampling.BOX)
            image.paste(tiny.resize(area.size, Image.Resampling.NEAREST), box[:2])
        elif self.kind in ('text', 'step'):
            a, b, c, e = self.caption(image.size)
            if self.kind == 'step':
                r = self.radius
                if self.text:
                    d.line((x, y, a if a > x else c, (b+e)//2), fill=color, width=2)
                d.ellipse((x-r, y-r, x+r, y+r), fill=color, outline='white', width=2)
                d.text((x, y-1), str(self.number), font=font(r), fill='white', anchor='mm')
            if self.text:
                d.rounded_rectangle((a, b, c, e), 5, fill='white', outline=color)
                d.text((a+5, (b+e)//2-1), self.text, font=font(13+w*2), fill=color, anchor='lm')


class Drawing:
    def __init__(self, image):
        check_size(*image.size)
        self.base = image.convert('RGB')
        self.marks = ()
        self.past, self.future = [], []
        self.index = None
        self.anchor = self.origin = None
        self.before = None

    @property
    def active(self):
        return self.marks[self.index] if self.index is not None else None

    def begin(self, kind, p, color='#ea3845', width=3):
        self.finish()
        self.before, self.anchor = self.marks, p
        # Resolve existing labels before creating a new mark, even if the field still has focus.
        self.index = next((i for i in reversed(range(len(self.marks))) if self.marks[i].hits(p, self.base.size)), None)
        if self.index is None:
            number = 1 + sum(m.kind == 'step' for m in self.marks) if kind == 'step' else 0
            self.index = len(self.marks)
            self.marks += (Mark(kind, (p,), color, width, number),)
        self.origin = self.active.points[0]

    def update(self, **values):
        i = self.index
        if i is not None:
            self.marks = self.marks[:i] + (replace(self.active, **values),) + self.marks[i+1:]

    def drag(self, p):
        m = self.active
        if m is None:
            return
        if m.kind in ('step', 'text'):
            target = tuple(max(0, min(n-1, a + b - c)) for a, b, c, n in zip(self.origin, p, self.anchor, self.base.size))
            self.update(points=(target,))
        elif m.kind == 'pen':
            if m.points[-1] != p:
                self.update(points=m.points + (p,))
        else:
            self.update(points=(self.anchor, p))

    def finish(self):
        if self.before is None:
            return
        if self.active.kind == 'text' and not self.active.text.strip():
            self.marks = self.marks[:self.index] + self.marks[self.index+1:]
        if self.marks != self.before:
            self.past.append(self.before)
            self.past = self.past[-80:]
            self.future.clear()
        self.index = self.before = None

    def undo(self, redo=False):
        self.finish()
        source, dest = (self.future, self.past) if redo else (self.past, self.future)
        if source:
            dest.append(self.marks)
            self.marks = source.pop()

    def render(self):
        result = self.base.copy()
        for mark in self.marks:
            mark.paint(result)
        return result


class Stitcher:
    """Find a vertical overlap, rejecting uninformative and inconsistent matches."""
    def __init__(self, frame):
        check_size(*frame.size)
        self.last = self.image = frame.convert('RGB')

    def add(self, frame):
        if frame.size != self.last.size:
            raise ValueError('画面尺寸变了，请重新框选。')
        frame = frame.convert('RGB')
        w, h = frame.size
        if ImageChops.difference(frame, self.last).getbbox() is None:
            return 0
        if h < 48 or w < 20:
            raise ValueError('长截图的选区太小。')
        def strips(im):
            return im.crop((w//20, 0, w-w//20, h)).convert('L').resize((48, h), Image.Resampling.BOX)
        old, new = strips(self.last), strips(frame)
        # Compare full rows. The centre of a page is often empty, particularly in narrow columns.
        overlap = max(24, h//6)
        offset = min(h//12, 32)
        valid = []
        a_bytes, b_bytes = old.tobytes(), new.tobytes()
        stride = old.width
        for shift in range(1, h-overlap+1):
            stop = h-shift-offset
            if stop <= offset + 8:
                continue
            step = max(1, (stop-offset)//18)
            mismatches = 0
            for y in range(offset, stop, step):
                a0, b0 = (y+shift)*stride, y*stride
                mismatches += a_bytes[a0:a0+stride] != b_bytes[b0:b0+stride]
            valid.append((mismatches / len(range(offset, stop, step)), shift))
        scores = []
        for rank, (error, dy) in enumerate(sorted(valid)):
            if rank >= 120 and error > 0:
                break
            a = old.crop((0, dy+offset, 48, h-offset))
            b = new.crop((0, offset, 48, h-dy-offset))
            if ImageStat.Stat(b).stddev[0] < 3:
                continue
            scores.append((ImageStat.Stat(ImageChops.difference(a, b)).mean[0], dy))
        scores.sort()
        if not scores or scores[0][0] > 3 or (len(scores)>1 and scores[1][0] <= scores[0][0]+.05):
            raise ValueError('无法确定重叠处，请回滚一点并避开固定栏。')
        delta = scores[0][1]
        check_size(w, self.image.height+delta)
        result = Image.new('RGB', (w, self.image.height+delta))
        result.paste(self.image)
        result.paste(frame.crop((0, h-delta, w, h)), (0, self.image.height))
        self.last, self.image = frame, result
        return delta
