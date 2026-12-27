#!/bin/bash
# Run only against the product of an Xcode archive produced from this checkout.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
archive="${1:?Pass the path of the Switchrail .xcarchive}"
app="$archive/Products/Applications/Switchrail.app"
plist="$app/Contents/Info.plist"
bin="$app/Contents/MacOS/Switchrail"
resources="$app/Contents/Resources"
expect() {
    if [[ "$(plutil -extract "$1" raw -o - "$plist")" != "$2" ]]; then
        echo "Unexpected $1" >&2; exit 1
    fi
}
expect CFBundleIdentifier com.dpinney.Switchrail
expect CFBundleShortVersionString "$(<"$here/../VERSION")"
expect CFBundleIconFile Switchrail
expect LSUIElement true
cmp "$here/../assets/AppIcon.icns" "$resources/Switchrail.icns"
for code in en es fr ja zh; do
    plutil -lint "$resources/$code.lproj/Localizable.strings" >/dev/null
done
[[ ! -e "$resources/update-locally.sh" && ! -e "$app/Contents/Frameworks/Sparkle.framework" ]]
codesign --verify --strict --deep --all-architectures "$app"
for arch in arm64 x86_64; do
    lipo "$bin" -verify_arch "$arch"
    details="$(codesign --display --verbose=3 --arch "$arch" "$app" 2>&1)"
    grep -Eq '^CodeDirectory .*flags=.*runtime' <<<"$details"
done
"$bin" --self-check
if [[ "${CHECK_UI:-0}" == 1 ]]; then
    "$bin" --ui-self-check
fi
echo 'Universal archive checks passed. Distribution signing and notarization are separate.'
