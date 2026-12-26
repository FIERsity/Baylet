#!/bin/bash
# Package a previously verified universal .app as a disk image and ZIP.
set -euo pipefail
cd "$(dirname "$0")/.."
dist="$(cd "${BAYLET_DIST_DIR:-$PWD/dist}" && pwd -P)"
app="$dist/Baylet.app"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
base="Baylet-$version-universal"
xcrun lipo "$app/Contents/MacOS/Baylet" -verify_arch arm64 x86_64
codesign --verify --all-architectures --deep --strict "$app"
stage="$(mktemp -d "$dist/installer.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
xcrun swift scripts/DiskImage.swift "$stage"
xcrun swift scripts/CompactIcon.swift "$app/Contents/Resources/Baylet.icns" "$stage/Volume.icns"
python3 -m dmgbuild -s scripts/dmg-settings.py -Dapp="$app" -Dvolume_icon="$stage/Volume.icns" \
    -Dart="$stage/Background.png" Baylet "$stage/$base.dmg"
ditto -c -k --keepParent --norsrc --zlibCompressionLevel 9 "$app" "$stage/$base.zip"
hdiutil verify "$stage/$base.dmg"
unzip -tq "$stage/$base.zip"
(
  cd "$stage"
  shasum -a 256 "$base.dmg" "$base.zip" > SHA256SUMS
)
mkdir -p "$dist/release"
mv "$stage/$base.dmg" "$stage/$base.zip" "$stage/SHA256SUMS" "$dist/release/"
(cd "$dist/release" && shasum -a 256 -c SHA256SUMS)
