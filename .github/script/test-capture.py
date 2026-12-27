"""On a disposable GitHub desktop, click the installed app and inspect only the size of its own output."""
import ctypes as ct
from ctypes import wintypes as w
import hashlib
import os
from pathlib import Path
import struct
import subprocess
import sys
import time

if (os.environ.get('GITHUB_ACTIONS'), os.environ.get('RUNNER_ENVIRONMENT'), sys.platform) != ('true', 'github-hosted', 'win32'):
    raise SystemExit('Only available on the temporary Windows runner.')

u, kernel = ct.windll.user32, ct.windll.kernel32
u.SetProcessDpiAwarenessContext(ct.c_void_p(-4))
u.FindWindowW.argtypes = [w.LPCWSTR, w.LPCWSTR]
u.FindWindowW.restype = w.HWND
u.PostMessageW.argtypes = [w.HWND, w.UINT, w.WPARAM, w.LPARAM]
u.GetClipboardData.argtypes = [w.UINT]
u.GetClipboardData.restype = w.HANDLE
kernel.GlobalLock.argtypes, kernel.GlobalLock.restype = [w.HGLOBAL], ct.c_void_p
kernel.GlobalUnlock.argtypes = [w.HGLOBAL]


def wait_for(fn, title, limit=24):
    until = time.monotonic() + limit
    while time.monotonic() < until:
        value = fn()
        if value:
            return value
        time.sleep(.2)
    raise TimeoutError(title)


def window(title):
    h = u.FindWindowW(None, title)
    return h if h and u.IsWindowVisible(h) else None


def image_size():
    if not u.IsClipboardFormatAvailable(8) or not u.OpenClipboard(None):
        return None
    try:
        handle = u.GetClipboardData(8)
        ptr = kernel.GlobalLock(handle) if handle else None
        if not ptr:
            return None
        try:
            _, width, height = struct.unpack('<Iii', ct.string_at(ptr, 12))
            return width, abs(height)
        finally:
            kernel.GlobalUnlock(handle)
    finally:
        u.CloseClipboard()


installer, = Path('release').glob('*.exe')
print('Installer SHA-256', hashlib.sha256(installer.read_bytes()).hexdigest(), flush=True)
folder = Path(os.environ['RUNNER_TEMP']) / 'MyShot Capture Test'
assert not folder.exists()
subprocess.run([installer.resolve(), '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/DIR='+str(folder)], check=True, timeout=80)
app = subprocess.Popen([folder / 'MyShot.exe'])
try:
    main = wait_for(lambda: window('MyShot'), 'No launcher')
    pid = w.DWORD()
    u.GetWindowThreadProcessId(main, ct.byref(pid))
    assert pid.value == app.pid
    time.sleep(2)
    bounds = w.RECT()
    u.GetClientRect(main, ct.byref(bounds))
    x, y = int(bounds.right * .72), int(bounds.bottom * .24)
    print('NSH client size', bounds.right, bounds.bottom, flush=True)
    assert x > 100 and y > 50
    xy = x | (y << 16)
    for msg, flag in [(0x200,0), (0x201,1), (0x202,0)]:
        assert u.PostMessageW(main, msg, flag, xy)
        time.sleep(.14)
    panel = wait_for(lambda: window('MyShot  ·  标注'), 'Capture did not open the editor')
    print('Full screen editor opened from the installed NSH host.', flush=True)
    time.sleep(1)
    seq = u.GetClipboardSequenceNumber()
    u.SetForegroundWindow(panel)
    u.PostMessageW(panel, 0x100, 13, 0x1c0001)
    u.PostMessageW(panel, 0x101, 13, 0xc01c0001)
    wait_for(lambda: u.GetClipboardSequenceNumber() != seq, 'The editor did not update the clipboard')
    size = wait_for(image_size, 'No image copied')
    expected = u.GetSystemMetrics(0), u.GetSystemMetrics(1)
    print('Clipboard bitmap dimensions', size, 'primary display', expected, flush=True)
    assert size == expected and size[0] > 0 and size[1] > 0
    wait_for(lambda: not u.IsWindow(panel), 'Editor did not close after copying')
    assert app.poll() is None
    u.PostMessageW(main, 0x10, 0, 0)
    assert app.wait(timeout=12) == 0
finally:
    if app.poll() is None:
        app.terminate()
        app.wait(timeout=12)
