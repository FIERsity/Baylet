#!/bin/bash
# Package a previously verified universal .app as a disk image and ZIP.
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/dist/Baylet.app"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
base="Baylet-$version-universal"
xcrun lipo "$app/Contents/MacOS/Baylet" -verify_arch arm64 x86_64
codesign --verify --all-architectures --deep --strict "$app"
stage="$(mktemp -d "$PWD/dist/installer.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
xcrun swift scripts/DiskImage.swift "$stage"
python3 -m dmgbuild -s scripts/dmg-settings.py -Dapp="$app" -Dart="$stage/Background.png" Baylet "$stage/$base.dmg"
ditto -c -k --keepParent --sequesterRsrc "$app" "$stage/$base.zip"
hdiutil verify "$stage/$base.dmg"
unzip -tq "$stage/$base.zip"
(
  cd "$stage"
  shasum -a 256 "$base.dmg" "$base.zip" > SHA256SUMS
)
mkdir -p dist/release
mv "$stage/$base.dmg" "$stage/$base.zip" "$stage/SHA256SUMS" dist/release/
(cd dist/release && shasum -a 256 -c SHA256SUMS)
