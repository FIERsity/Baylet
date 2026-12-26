#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=26.0
build_dir="${BAYLET_BUILD_DIR:-$PWD/.build}"
swift build --scratch-path "$build_dir" -c release --product Baylet
bin="$(swift build --scratch-path "$build_dir" -c release --show-bin-path)"
stage="$(mktemp -d "$build_dir/package.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/Baylet.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$stage/Baylet.iconset" dist
cp Resources/Info.plist "$app/Contents/"
plutil -lint "$app/Contents/Info.plist"
install -m 755 "$bin/Baylet" "$app/Contents/MacOS/Baylet"
xcrun swift scripts/Icon.swift "$stage/Baylet.iconset"
iconutil --convert icns "$stage/Baylet.iconset" --output "$app/Contents/Resources/Baylet.icns"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --verbose=2 "$app"
ditto -c -k --keepParent --sequesterRsrc "$app" "$stage/Baylet.zip"
# Only replace reproducible build products from this script.
if [[ -e dist/Baylet.app ]]; then
    if [[ "$(plutil -extract CFBundleIdentifier raw dist/Baylet.app/Contents/Info.plist)" != "io.github.FIERsity.Baylet" ]]; then
        echo "Unexpected existing bundle. Preserving it." >&2
        exit 1
    fi
    mv dist/Baylet.app "$stage/previous.app"
fi
mv "$app" dist/Baylet.app
mv "$stage/Baylet.zip" dist/Baylet.zip
printf 'Ready: %s/dist/Baylet.app\n' "$PWD"
