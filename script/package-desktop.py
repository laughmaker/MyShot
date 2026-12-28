"""Build on the target OS, from a clean checkout. See README for dependencies."""
import importlib.metadata
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

repo = Path(__file__).resolve().parents[1]
work = repo / 'desktop'
# The released archive includes its runtime. Without this variable NSH will compile
# a different runner from Rust sources whenever Cargo happens to be on PATH.
cli = Path(shutil.which('nsh') or 'nsh').resolve(strict=True)
runtime = cli.parents[1] / 'runtime'
os.environ.setdefault('NSH_RUNTIME', str(runtime.resolve(strict=True)))
config = json.loads((work / 'nsh.json').read_bytes())
macos = json.loads((repo / 'macos/nsh.json').read_bytes())
version = config['version']
if config['name'] != 'MyShot' or config['id'] != 'io.github.laughmaker.myshot':
    raise ValueError('Expected MyShot with application ID io.github.laughmaker.myshot')
for field in ('name', 'id', 'version'):
    if config[field] != macos[field]:
        raise ValueError(f'Mismatched {field} in desktop/nsh.json and macos/nsh.json')
release = repo / 'release'
release.mkdir(exist_ok=True)
licenses = work / 'licenses'
licenses.mkdir(exist_ok=True)
shutil.copyfile(repo / 'third_party/NSH-LICENSE-APACHE.txt', licenses / 'NSH-LICENSE-APACHE.txt')
worker = work / 'worker'
if worker.exists() and any(worker.iterdir()):
    raise RuntimeError('A clean desktop/worker directory is required for a new package.')


def run(*args, **kw):
    subprocess.run([str(a) for a in args], cwd=work, check=True, timeout=300, **kw)


def linux(temp):
    worker.mkdir(exist_ok=True)
    for source in ('drawing.py', 'system_io.py', 'editor.py', 'selftest.py'):
        shutil.copyfile(work / source, worker / source)
    entry = worker / 'ShotEngine'
    # System Python is managed by apt. Isolated mode keeps user modules out of the installed app.
    entry.write_text('#!/usr/bin/python3 -I\nimport sys, os\nsys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))\n'
                     + (work / 'capture.py').read_text(encoding='utf8'), encoding='utf8')
    entry.chmod(0o755)
    run('nsh', 'package', '--target', 'linux', '--format', 'deb', '-o', temp)
    package, = temp.glob('*.deb')
    tree = temp / 'deb'
    run('dpkg-deb', '--raw-extract', package, tree)
    control = tree / 'DEBIAN/control'
    lines = control.read_text().splitlines()
    deps = ['python3 (>= 3.10)', 'python3-tk', 'python3-pil.imagetk', 'python3-dbus', 'python3-gi',
            'xclip', 'wl-clipboard', 'fonts-noto-cjk', 'xdg-desktop-portal']
    assert sum(line.startswith('Depends: ') for line in lines) == 1
    lines = [line+', '+', '.join(deps) if line.startswith('Depends: ') else line for line in lines]
    lines = ['Maintainer: MyShot <1858816+laughmaker@users.noreply.github.com>' if line.startswith('Maintainer:') else line for line in lines]
    lines += ['Recommends: tesseract-ocr, tesseract-ocr-chi-sim']
    control.write_text('\n'.join(lines) + '\n')
    app = tree / 'usr/lib' / config['id']
    assert os.access(app / 'MyShot', os.X_OK) and os.access(app / 'nsh/assets/worker/ShotEngine', os.X_OK)
    output = release / f'MyShot-{version}-Linux-amd64.deb'
    assert not output.exists()
    run('dpkg-deb', '--root-owner-group', '-Zxz', '-z5', '--build', tree, output)
    run('dpkg-deb', '--info', output)


def windows(temp):
    from PIL import Image
    with Image.open(work / 'AppIcon.png') as icon:
        icon.save(temp / 'icon.ico', sizes=[(n, n) for n in (16, 32, 48, 64, 128, 256)])
    for package in ('pyinstaller', 'pillow'):
        dist = importlib.metadata.distribution(package)
        files = [f for f in dist.files if f.name.lower().startswith(('license', 'copying', 'notice'))
                 and dist.locate_file(f).is_file()]
        if not files:
            raise RuntimeError('Missing license for ' + package)
        for n, item in enumerate(files):
            shutil.copyfile(dist.locate_file(item), licenses / f'{package}-{n}.txt')
    shutil.copyfile(Path(sys.base_prefix) / 'LICENSE.txt', licenses / 'Python.txt')
    for file in (Path(sys.base_prefix) / 'tcl').glob('*/license.terms'):
        shutil.copyfile(file, licenses / f'{file.parent.name}.txt')
    run(sys.executable, '-m', 'PyInstaller', '--noconfirm', '--onedir', '--windowed', '--noupx',
        '--name', 'ShotEngine', '--icon', temp / 'icon.ico', '--specpath', temp, '--workpath', temp / 'freeze',
        '--distpath', temp / 'bundle', '--log-level', 'WARN', 'capture.py')
    shutil.copytree(temp / 'bundle/ShotEngine', worker, dirs_exist_ok=True)
    run('nsh', 'package', '--target', 'windows', '-o', temp / 'app')
    exe, = (temp / 'app').glob('*/MyShot.exe')
    assert (exe.parent / 'nsh/assets/worker/ShotEngine.exe').is_file()
    target = release / f'MyShot-{version}-Windows-x64-Setup.exe'
    assert not target.exists()
    compiler = shutil.which('ISCC') or Path(os.environ['ProgramFiles(x86)']) / 'Inno Setup 6/ISCC.exe'
    run(compiler, '/Qp', '/DAppVersion='+version, '/DSourceApp='+str(exe.parent), '/DAppIcon='+str(temp / 'icon.ico'),
        '/O'+str(release), repo / 'script/windows.iss')
    assert target.is_file()


with tempfile.TemporaryDirectory(prefix='myshot-pkg-') as scratch:
    folder = Path(scratch)
    run('nsh', 'check')
    run('nsh', 'test')
    run(sys.executable, 'selftest.py')
    {'linux': linux, 'win32': windows}[sys.platform](folder)
