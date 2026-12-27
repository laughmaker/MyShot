"""Checks for the installed helper. Does not read the desktop, clipboard or personal files."""
import tempfile
from pathlib import Path
from PIL import Image, ImageChops
from drawing import Drawing, Stitcher, check_size
from editor import Editor, export


def exercise():
    page = Image.effect_noise((480, 960), 94).convert('RGB')
    def frame(y):
        return page.crop((0, y, 480, y+480))
    stitch = Stitcher(frame(0))
    assert [stitch.add(frame(i)) for i in (0, 125, 240, 480)] == [0, 125, 115, 240]
    assert stitch.image.size == page.size and ImageChops.difference(stitch.image, page).getbbox() is None
    for invalid in [Image.new('RGB', (480, 480)), Image.new('RGB', (15, 60))]:
        try:
            stitch.add(invalid)
            raise AssertionError('accepted disjoint frames')
        except ValueError:
            assert stitch.image == page
    # A narrow column of text with a blank centre must not alias a shorter shift.
    from PIL import ImageDraw
    from drawing import font
    sparse = Image.new('RGB', (820, 1200), 'white')
    pen = ImageDraw.Draw(sparse)
    for row in range(60):
        pen.text((26, row*20), f'Line number {row}: paragraph {row*row}', font=font(14), fill='#1d355c')
    for dy in (70, 138, 240, 326, 450):
        sequence = Stitcher(sparse.crop((0,0,820,720)))
        assert sequence.add(sparse.crop((0,dy,820,720+dy))) == dy
        assert sequence.image == sparse.crop((0,0,820,720+dy))
    doc = Drawing(frame(0))
    for i, kind in enumerate(('rect', 'ellipse', 'arrow', 'pen', 'mosaic', 'step', 'text')):
        before = doc.render()
        doc.begin(kind, (60*i+8, 50*i+8))
        doc.drag((60*i+35, 50*i+32))
        if kind in ('step', 'text'):
            doc.update(text='标注')
        doc.finish()
        assert doc.render() != before
        doc.undo()
        assert doc.render() == before
        doc.undo(True)
        assert len(doc.marks) == i+1
    doc.begin('step', (335, 282))
    doc.drag((230, 85))
    doc.update(text='步骤12')
    doc.finish()
    assert len(doc.marks) == 7 and doc.marks[5].text == '步骤12' and doc.marks[5].number == 1
    doc.undo()
    assert doc.marks[5].text == '标注'
    with tempfile.TemporaryDirectory(prefix='myshot-check-') as work:
        pic = doc.render()
        for suffix in ('.png', '.jpg'):
            path = Path(work) / ('画面' + suffix)
            export(pic, path)
            with Image.open(path) as saved:
                saved.load()
                assert saved.size == pic.size
                if suffix == '.png':
                    assert pic == saved.convert('RGB')
    try:
        check_size(32000, 32000)
        raise AssertionError('accepted a very large canvas')
    except ValueError:
        pass


def smoke(root):
    exercise()
    failures = []
    root.report_callback_exception = lambda cls, exc, trace: failures.append(repr(exc))
    window = Editor(root, Image.new('RGB', (420, 256), '#f0f2f5'))
    root.update()
    window.choose('step')
    c = window.canvas
    x, y = window.offset
    def gesture(a, b):
        c.event_generate('<ButtonPress-1>', x=x+a, y=y+94)
        c.event_generate('<B1-Motion>', x=x+b, y=y+94)
        c.event_generate('<ButtonRelease-1>', x=x+b, y=y+94)
        root.update()
        assert not failures, failures
        assert window.field is not None
    gesture(56, 56)
    window.field.insert('end', '步骤')
    gesture(56, 170)
    window.field.insert('end', '1')
    window.enter(None)
    gesture(170, 85)
    window.field.insert('end', '2')
    window.enter(None)
    assert len(window.doc.marks) == 1
    mark = window.doc.marks[0]
    assert mark.text == '步骤12' and mark.points[0] == (85, 94)
    assert window.doc.render() != window.doc.base and not failures
    for source, target in [(85, 405), (405, 15)]:
        gesture(source, target)
        box = c.bbox(window.field_id)
        badge = x+target
        assert box and (box[2] < badge-16 or box[0] > badge+16), (box, badge)
        assert window.field.get() == '步骤12'
    assert len(window.doc.marks) == 1 and not failures
    root.destroy()


if __name__ == '__main__':
    exercise()
    print('Drawing, undo/redo, stitching, PNG and JPEG checks passed.')
