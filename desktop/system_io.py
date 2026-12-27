"""User-initiated desktop capture and clipboard transfer. No network calls."""
import ctypes as ct
from io import BytesIO
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time
from urllib.parse import unquote, urlparse

from PIL import Image, ImageGrab, ImageOps
from drawing import check_size

WINDOWS = sys.platform == 'win32'
WAYLAND = bool(os.environ.get('WAYLAND_DISPLAY') or os.environ.get('XDG_SESSION_TYPE') == 'wayland')


def set_dpi():
    if WINDOWS:
        try:
            ct.windll.user32.SetProcessDpiAwarenessContext(ct.c_void_p(-4))
        except AttributeError:
            ct.windll.user32.SetProcessDPIAware()


def open_image(path):
    with Image.open(path) as im:
        check_size(*im.size)
        return ImageOps.exif_transpose(im).convert('RGB')


def portal():
    import dbus
    from dbus.mainloop.glib import DBusGMainLoop
    from gi.repository import GLib
    DBusGMainLoop(set_as_default=True)
    bus = dbus.SessionBus()
    name = 'org.freedesktop.portal.Desktop'
    obj = bus.get_object(name, '/org/freedesktop/portal/desktop')
    token = 'myshot' + os.urandom(10).hex()
    sender = bus.get_unique_name().lstrip(':').replace('.', '_')
    predicted = f'/org/freedesktop/portal/desktop/request/{sender}/{token}'
    loop, answer = GLib.MainLoop(), []
    def done(code, result):
        answer.append(str(result.get('uri', '')) if code == 0 else '')
        loop.quit()
    def watch(path):
        return bus.add_signal_receiver(done, signal_name='Response', dbus_interface='org.freedesktop.portal.Request',
                                       bus_name=name, path=path)
    receiver = watch(predicted)
    try:
        path = str(obj.Screenshot('', {'handle_token': token, 'interactive': dbus.Boolean(False)},
                                  dbus_interface='org.freedesktop.portal.Screenshot'))
        if path != predicted:
            receiver.remove()
            receiver = watch(path)
        GLib.timeout_add_seconds(120, lambda: loop.quit() or False)
        if not answer:
            loop.run()
    finally:
        receiver.remove()
    if not answer:
        raise RuntimeError('系统截图服务没有响应。请检查桌面门户是否可用。')
    if not answer[0]:
        raise InterruptedError('已取消')
    uri = urlparse(answer[0])
    if uri.scheme != 'file' or uri.netloc not in ('', 'localhost'):
        raise ValueError('桌面门户未返回本机图片。')
    # The returned file belongs to the portal. Never remove paths supplied by another process.
    return open_image(unquote(uri.path))


def grab():
    if WINDOWS:
        return ImageGrab.grab(all_screens=False).convert('RGB')
    if WAYLAND:
        return portal()
    return ImageGrab.grab(xdisplay=os.environ.get('DISPLAY', '')).convert('RGB')


def clipboard_image():
    if WINDOWS:
        result = ImageGrab.grabclipboard()
        if isinstance(result, Image.Image):
            check_size(*result.size)
            return result.convert('RGB')
    else:
        cmd = ['/usr/bin/wl-paste', '--no-newline', '--type', 'image/png'] if WAYLAND else [
            '/usr/bin/xclip', '-selection', 'clipboard', '-t', 'image/png', '-out']
        data = subprocess.run(cmd, capture_output=True, timeout=8)
        if not data.returncode and data.stdout:
            return open_image(BytesIO(data.stdout))
    raise ValueError('剪贴板里没有可用的图片。')


def copy_windows(data, handle):
    from ctypes import wintypes as w
    k, u = ct.WinDLL('kernel32', use_last_error=True), ct.WinDLL('user32', use_last_error=True)
    k.GlobalAlloc.argtypes, k.GlobalAlloc.restype = [w.UINT, ct.c_size_t], w.HGLOBAL
    k.GlobalLock.argtypes, k.GlobalLock.restype = [w.HGLOBAL], ct.c_void_p
    k.GlobalUnlock.argtypes = k.GlobalFree.argtypes = [w.HGLOBAL]
    k.GlobalFree.restype = w.HGLOBAL
    u.OpenClipboard.argtypes = [w.HWND]
    u.SetClipboardData.argtypes, u.SetClipboardData.restype = [w.UINT, w.HANDLE], w.HANDLE
    block = k.GlobalAlloc(2, len(data))
    if not block:
        raise MemoryError()
    try:
        target = k.GlobalLock(block)
        if not target:
            raise ct.WinError(ct.get_last_error())
        ct.memmove(target, data, len(data))
        k.GlobalUnlock(block)
        for _ in range(12):
            if u.OpenClipboard(handle):
                break
            time.sleep(.025)
        else:
            raise OSError('剪贴板正在被使用。')
        try:
            if not u.EmptyClipboard() or not u.SetClipboardData(8, block):  # CF_DIB
                raise ct.WinError(ct.get_last_error())
            block = None  # Windows owns the allocation from this point.
        finally:
            u.CloseClipboard()
    finally:
        if block:
            k.GlobalFree(block)


def copy_image(image, handle):
    buf = BytesIO()
    if WINDOWS:
        image.convert('RGB').save(buf, 'BMP')
        copy_windows(buf.getvalue()[14:], handle)
    else:
        image.save(buf, 'PNG')
        cmd = ['/usr/bin/wl-copy', '--type', 'image/png'] if WAYLAND else [
            '/usr/bin/xclip', '-selection', 'clipboard', '-t', 'image/png', '-in']
        # A clipboard owner stays alive after the editor closes. Its streams must not hold the parent open.
        subprocess.run(cmd, input=buf.getvalue(), check=True, timeout=8,
                       stderr=subprocess.DEVNULL, stdout=subprocess.DEVNULL, start_new_session=True)


def recognize(image):
    if WINDOWS:
        tool = Path(os.environ.get('ProgramFiles', r'C:\Program Files')) / 'Tesseract-OCR/tesseract.exe'
    else:
        tool = Path('/usr/bin/tesseract')
    if not tool.is_file():
        raise RuntimeError('本机未安装 Tesseract OCR。请先安装并添加所需的语言包。')
    kwargs = {'capture_output': True, 'timeout': 40, 'creationflags': subprocess.CREATE_NO_WINDOW if WINDOWS else 0}
    langs = subprocess.run([str(tool), '--list-langs'], **kwargs).stdout.decode('utf-8', 'replace').splitlines()
    selected = '+'.join(lang for lang in ('chi_sim', 'eng', 'chi_tra') if lang in langs)
    if not selected:
        raise RuntimeError('请安装中文或英文 Tesseract 语言包。')
    buf = BytesIO()
    image.save(buf, 'PNG')
    result = subprocess.run([str(tool), 'stdin', 'stdout', '-l', selected], input=buf.getvalue(), check=True, **kwargs)
    return result.stdout.decode('utf-8', 'replace').strip()
