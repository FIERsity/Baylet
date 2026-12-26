#!/bin/bash
# Exercise the installed executable with all development tools deliberately
# inaccessible. This test adds restrictions for one child process only.
set -euo pipefail
app="$(cd "$1" && pwd -P)"
exe="$app/Contents/MacOS/Baylet"
test -x "$exe"
/usr/bin/codesign --verify --all-architectures --deep --strict "$app"
profile='(version 1)
(allow default)
(deny file-read* (subpath "/Applications/Xcode.app")
                 (subpath "/Library/Developer")
                 (subpath "/Applications/Xcode-beta.app")
                 (subpath "/usr/local")
                 (subpath "/opt/homebrew"))
(deny process-exec (literal "/usr/bin/xcrun")
                   (literal "/usr/bin/xcodebuild")
                   (literal "/usr/bin/swift")
                   (literal "/usr/bin/swiftc")
                   (literal "/usr/bin/clang"))'
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
export DEVELOPER_DIR=/nonexistent-baylet-developer-directory
# Stay native even when run from a translated terminal. Never force Intel
# execution on Apple silicon: macOS may flag it as requiring Rosetta.
if [[ "$(/usr/sbin/sysctl -in sysctl.proc_translated 2>/dev/null || true)" == 1 ]]; then
    /usr/bin/sandbox-exec -p "$profile" /usr/bin/arch -arm64 "$exe" --check-installation
else
    /usr/bin/sandbox-exec -p "$profile" "$exe" --check-installation
fi
