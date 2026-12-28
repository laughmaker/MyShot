#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.local/bin:$PATH"
export TMPDIR="${HOME:?}/tmp"
mkdir -p "$TMPDIR" worker licenses
cp ../third_party/NSH-LICENSE-APACHE.txt licenses/
xcrun swift script/Artwork.swift
arch=$(uname -m)
if [ "$arch" != arm64 ]; then printf '本构建脚本针对 Apple Silicon。\n' >&2; exit 2; fi
mode=${1:-}
output=${MYSHOT_BUILD_DIR:-dist}
case "$mode" in
    ''|--check|--check-offscreen|--debug) ;;
    *) printf 'Usage: %s [--check|--check-offscreen|--debug]\n' "$0" >&2; exit 2 ;;
esac
nsh check
nsh test
if [[ $mode == --check || $mode == --check-offscreen ]]; then
    nsh test --target macos App.tsx < script/macos.steps.js
fi
flags=(-file-prefix-map "$PWD=macos" -swift-version 6 -default-isolation MainActor -target arm64-apple-macos14.0 -parse-as-library -whole-module-optimization)
if [[ $mode != --debug ]]; then flags+=(-O); fi
xcrun swiftc "${flags[@]}" native/*.swift -o worker/ShotEngine
codesign --force --sign - --identifier io.github.laughmaker.myshot.ShotEngine worker/ShotEngine
if [[ $mode == --check-offscreen ]]; then
    printf '离屏检查，跳过 ScreenCaptureKit 自建窗口截图与录制。\n'
    worker/ShotEngine --self-test --offscreen
elif [[ $mode == --check || $mode == --debug ]]; then
    worker/ShotEngine --self-test
fi
if [[ $mode == --debug ]]; then exit 0; fi
nsh package --target macos --sign - -o "$output"
app="$output/MyShot.app"
# Install the optically checked sizes before link-host signs the finished bundle.
iconutil -c icns .nsh/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
python3 script/link-host.py "$app"
worker="$app/Contents/Resources/nsh/assets/worker/ShotEngine"
test -x "$worker"
cmp assets/CaptureSuccess.wav "$app/Contents/Resources/nsh/assets/assets/CaptureSuccess.wav"
cmp assets/tray.svg "$app/Contents/Resources/nsh/assets/assets/tray.svg"
test -s "$app/Contents/Resources/AppIcon.icns"
# NSH re-signs executable assets. Check the linked Mach-O identity and validate both signatures.
worker_uuid() { xcrun dwarfdump --uuid "$1" | awk '/^UUID: / && /\(arm64\)/ { print $2 }'; }
expected=$(worker_uuid worker/ShotEngine)
test -n "$expected"
test "$expected" = "$(worker_uuid "$worker")"
codesign --verify --strict worker/ShotEngine
plist="$app/Contents/Info.plist"
plutil -lint "$plist"
if /usr/libexec/PlistBuddy -c "Print :LSUIElement" "$plist" 2>/dev/null | awk '$1=="true"{seen=1}END{exit !seen}'; then echo "Dock 模式错误" >&2; exit 1; fi
test "$(plutil -extract CFBundleShortVersionString raw "$plist")" = "$(plutil -extract version raw nsh.json)"
test "$(plutil -extract CFBundleIdentifier raw "$plist")" = io.github.laughmaker.myshot
test "$(plutil -extract CFBundleVersion raw "$plist")" = "$(plutil -extract build raw nsh.json)"
python3 - <<'PYTHON'
import json, pathlib
assert f"版本 {json.loads(pathlib.Path('nsh.json').read_text())['version']}'" in pathlib.Path('ui/Preferences.tsx').read_text()
PYTHON
test "$(plutil -extract LSMinimumSystemVersion raw "$plist")" = 14.0
for key in NSMicrophoneUsageDescription NSAudioCaptureUsageDescription NSCameraUsageDescription NSScreenCaptureUsageDescription; do
    test -n "$(plutil -extract "$key" raw "$plist")"
done
if [[ $mode == --check || $mode == --check-offscreen ]]; then python3 script/smoke.py "$worker"; fi
codesign --verify --strict "$worker"
codesign --verify --deep --strict --verbose=2 "$app"
printf '应用已构建到 %s\n' "$app"
