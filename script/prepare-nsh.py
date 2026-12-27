"""Install the pinned NSH CLI and its matching native runtime into the runner's scratch directory."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys

assets = {
    'win32': ('nsh-windows-x86_64.zip', '1fd76c6694523373cdcc0e7fdc9c9c18d3e8d4e8bd88e7c925d0a51134435be6'),
    'linux': ('nsh-linux-x86_64.tar.gz', '2458511b198e31e2c561a5ca4ac34bc84d0f4bcf3359eff6980d3c23385087b5'),
}
name, digest = assets[sys.platform]
root = Path(os.environ['RUNNER_TEMP']) / 'nsh-0.11.1'
root.mkdir()
archive = root / name
subprocess.run(['curl', '--retry', '3', '--retry-all-errors', '-fsSL', '--max-time', '180',
                '-o', str(archive), 'https://github.com/longbridge/nsh/releases/download/v0.11.1/' + name], check=True)
if hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
    raise RuntimeError('Unexpected checksum for ' + name)
shutil.unpack_archive(archive, root)
exe = 'nsh.exe' if sys.platform == 'win32' else 'nsh'
cli, = [f for f in root.rglob(exe) if f.is_file() and f.parent.name == 'bin']
with Path(os.environ['GITHUB_PATH']).open('a', encoding='utf8') as out:
    print(cli.parent, file=out)
subprocess.run([cli, '--version'], check=True)
print('Verified NSH 0.11.1', name, digest)
