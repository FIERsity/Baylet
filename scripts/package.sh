#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=26.0
build_dir="${BAYLET_BUILD_DIR:-$PWD/.build}"
dist="${BAYLET_DIST_DIR:-$PWD/dist}"
mkdir -p "$build_dir" "$dist"
dist="$(cd "$dist" && pwd -P)"
# Build architecture slices separately so contributors can cross-compile
# a universal app on either Apple silicon or Intel without a project file.
case "${BAYLET_ARCHS:-universal}" in
    universal) archs=(arm64 x86_64) ;;
    native) archs=("$(uname -m)") ;;
    *) echo "Use universal or native for BAYLET_ARCHS" >&2; exit 2 ;;
esac
slices=()
for arch in "${archs[@]}"; do
    flags=(--scratch-path "$build_dir" -c release --triple "$arch-apple-macosx26.0")
    swift build "${flags[@]}" --product Baylet -Xswiftc -warnings-as-errors -Xswiftc -Osize -Xlinker -dead_strip
    bin="$(swift build "${flags[@]}" --show-bin-path)"
    slices+=("$bin/Baylet")
done
stage="$(mktemp -d "$build_dir/package.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/Baylet.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$stage/Baylet.iconset"
cp Resources/Info.plist "$app/Contents/"
plutil -lint "$app/Contents/Info.plist"
exe="$app/Contents/MacOS/Baylet"
if [[ "${#slices[@]}" == 1 ]]; then
    install -m 755 "${slices[0]}" "$exe"
else
    xcrun lipo -create "${slices[@]}" -output "$exe"
    chmod 755 "$exe"
fi
# SwiftPM leaves debug-map paths to the builder's working directory in the
# symbol table. Strip these before applying the final application signature.
xcrun strip -S -x "$exe"
if LC_ALL=C grep -aqE '/Users/|/var/folders/|/Applications/Xcode[^/]*\.app/' "$exe"; then
    echo "Local build paths detected in release binary" >&2
    exit 1
fi
xcrun lipo "$exe" -verify_arch "${archs[@]}"
xcrun swift scripts/Icon.swift "$stage/Baylet.iconset"
iconutil --convert icns "$stage/Baylet.iconset" --output "$app/Contents/Resources/Baylet.icns"
xcrun swift scripts/CompactIcon.swift "$app/Contents/Resources/Baylet.icns"
# Allow a developer to use an existing local Developer ID identity without
# exporting any certificate, account password or private key to GitHub.
if [[ -n "${BAYLET_SIGN_IDENTITY:-}" ]]; then
    codesign --force --options runtime --timestamp --sign "$BAYLET_SIGN_IDENTITY" "$app"
else
    codesign --force --options runtime --sign - --timestamp=none "$app"
fi
codesign --verify --all-architectures --strict --verbose=2 "$app"
for arch in "${archs[@]}"; do
    xcrun otool -arch "$arch" -L "$exe" | awk 'NR>1 && $1 !~ /^\/usr\/lib\// && $1 !~ /^\/System\/Library\// {print "Unexpected runtime dependency", $1; bad=1} END {exit bad}'
done
ditto -c -k --keepParent --norsrc --zlibCompressionLevel 9 "$app" "$stage/Baylet.zip"
# Only replace reproducible build products from this script.
if [[ -e "$dist/Baylet.app" ]]; then
    if [[ "$(plutil -extract CFBundleIdentifier raw "$dist/Baylet.app/Contents/Info.plist")" != "io.github.FIERsity.Baylet" ]]; then
        echo "Unexpected existing bundle. Preserving it." >&2
        exit 1
    fi
    mv "$dist/Baylet.app" "$stage/previous.app"
fi
mv "$app" "$dist/Baylet.app"
mv "$stage/Baylet.zip" "$dist/Baylet.zip"
printf 'Ready: %s/Baylet.app\n' "$dist"
