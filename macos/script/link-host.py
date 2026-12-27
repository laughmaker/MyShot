"""Link the Dock policy controller into the app with NSH's official macos-linker kit."""
from pathlib import Path
import json
import plistlib
import uuid
import shlex
import shutil
import subprocess
import sys
import tempfile

app = Path(sys.argv[1]).resolve(strict=True)
assert app.name == 'MyShot.app'
kit = Path(shutil.which('nsh')).resolve().parents[1] / 'runtime/macos/nsh-macos-app.link'
args = shlex.split((kit / 'link.rsp').read_text().replace('${KIT}', str(kit)))
assert args[args.index('-arch') + 1] == 'arm64'
args[args.index('-platform_version') + 2] = '14.0'
args[args.index('-syslibroot') + 1] = subprocess.check_output(['xcrun', '--sdk', 'macosx', '--show-sdk-path'], text=True).strip()
# Keep the kit's aliases so the linked runner supports all NSH components.
with tempfile.TemporaryDirectory(prefix='myshot-link-', dir=Path.home() / 'tmp') as tmp:
    checking = sys.argv[2:] == ['--test']
    if checking:
        isolated = Path(tmp) / app.name
        shutil.copytree(app, isolated)
        app = isolated
        domain = 'io.github.laughmaker.myshot.test.' + uuid.uuid4().hex
        manifest = app / 'Contents/Resources/nsh/app.json'
        manifest.write_text(json.dumps(dict(json.loads(manifest.read_bytes()), id=domain)))
        plist = app / 'Contents/Info.plist'
        plist.write_bytes(plistlib.dumps(dict(plistlib.loads(plist.read_bytes()), CFBundleIdentifier=domain)))
        # Compile a private probe into this copy only. The menu test must never take a screenshot
        # of the actual display, change the clipboard or start a real recording.
        probe = app / 'Contents/Resources/nsh/assets/worker/ShotEngine'
        assert probe.is_file() and probe.resolve(strict=True).is_relative_to(isolated)
        subprocess.run(['xcrun', 'swiftc', '-swift-version', '6', '-default-isolation', 'MainActor',
                        '-target', 'arm64-apple-macos14.0', '-parse-as-library', '-whole-module-optimization',
                        '-DMYSHOT_HOST_TEST', *sorted(Path('native').glob('*.swift')), '-o', probe],
                       check=True, timeout=100)
        subprocess.run(['codesign', '--force', '--sign', '-', str(probe)], check=True)
    obj = Path(tmp) / 'WindowPolicy.o'
    binary = Path(tmp) / 'MyShot'
    subprocess.run(['xcrun', 'clang', '-arch', 'arm64', '-mmacosx-version-min=14.0', '-fobjc-arc', '-O2',
                    *(['-include', 'tests/HostCheck.m'] if checking else []), '-c', 'host/WindowPolicy.m', '-o', obj], check=True)
    args.append(obj)
    if checking:
        # @available in the screenshot fixture needs Clang's platform availability runtime.
        clang_dir = Path(subprocess.check_output(['xcrun', 'clang', '-print-resource-dir'], text=True).strip())
        args += ['-framework', 'ScreenCaptureKit', '-framework', 'CoreGraphics', clang_dir / 'lib/darwin/libclang_rt.osx.a']
    link = subprocess.run(['xcrun', 'ld', *args, '-o', binary], stderr=subprocess.PIPE, text=True)
    warnings = set()
    for line in link.stderr.splitlines():
        if 'was built for newer' in line and line.startswith('ld: warning: object file'):
            warnings.add(line.split('/')[-1].split('.a[')[0].split('-')[0])
        else:
            print(line, file=sys.stderr)
    if warnings:
        print('NSH 预编译对象采用较新系统版本，早期系统兼容性未验证。', ', '.join(sorted(warnings)))
    link.check_returncode()
    target = app / 'Contents/MacOS/MyShot'
    assert target.resolve(strict=True) == target and binary.resolve(strict=True) == binary
    shutil.copy2(binary, target)
    subprocess.run(['codesign', '--force', '--sign', '-', str(app)], check=True)
    if checking:
        result = subprocess.run([target], stderr=subprocess.PIPE, text=True, timeout=25)
        print(result.stderr[-6000:])
        result.check_returncode()
        assert 'PASS 退出 MyShot' in result.stderr and 'FAIL ' not in result.stderr
