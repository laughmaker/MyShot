#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export TMPDIR="$HOME/tmp"
mkdir -p "$TMPDIR" release
work=$(mktemp -d "$TMPDIR/myshot-image.XXXXXXXX")
app="${1:-macos/dist/MyShot.app}"
version=$(plutil -extract version raw macos/nsh.json)
output="$PWD/release/MyShot-$version-macOS-arm64.dmg"
check() {
    local folder="$1" info="$1/Contents/Info.plist" key
    for key in CFBundleName CFBundleDisplayName CFBundleExecutable; do
        test "$(plutil -extract "$key" raw "$info")" = MyShot || { echo "Expected $key to be MyShot" >&2; exit 1; }
    done
    test "$(plutil -extract CFBundleIdentifier raw "$info")" = io.github.laughmaker.myshot
    test "$(plutil -extract CFBundleShortVersionString raw "$info")" = "$version"
    test -s "$folder/Contents/Resources/nsh/assets/licenses/NSH-LICENSE-APACHE.txt"
    for part in Contents/MacOS/MyShot Contents/Resources/nsh/assets/worker/ShotEngine; do
        test "$(lipo -archs "$folder/$part")" = arm64
        codesign --verify --strict "$folder/$part"
    done
    codesign --verify --deep --strict "$folder"
}
test ! -e "$output" || { echo "已经存在 $output" >&2; exit 1; }
check "$app"
mkdir -p "$work/root" "$work/volume"
ditto --norsrc --noextattr "$app" "$work/root/MyShot.app"
ln -s /Applications "$work/root/Applications"
hdiutil create -quiet -srcfolder "$work/root" -volname MyShot -format UDZO -fs HFS+ "$work/MyShot.dmg"
hdiutil verify -quiet "$work/MyShot.dmg"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$work/volume" "$work/MyShot.dmg"
trap 'hdiutil detach -quiet "$work/volume"' EXIT
check "$work/volume/MyShot.app"
test "$(readlink "$work/volume/Applications")" = /Applications
diff -qr "$app" "$work/volume/MyShot.app"
python3 macos/script/smoke.py "$work/volume/MyShot.app/Contents/Resources/nsh/assets/worker/ShotEngine"
cp "$work/MyShot.dmg" "$output"
shasum -a 256 "$output"
