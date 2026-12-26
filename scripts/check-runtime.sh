#!/bin/bash
# Exercise the installed executable with all development tools deliberately
# inaccessible. This test adds restrictions for one child process only.
set -euo pipefail
app="$1"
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
/usr/bin/sandbox-exec -p "$profile" "$exe" --check-installation
# Never prompt to install Rosetta. Also execute the Intel slice if the system
# already has a translation runtime and this is a universal build.
if [[ "$(/usr/bin/uname -m)" == arm64 && -f /Library/Apple/usr/libexec/oah/libRosettaRuntime ]] &&
    /usr/bin/file "$exe" | /usr/bin/grep -q x86_64; then
    /usr/bin/sandbox-exec -p "$profile" /usr/bin/arch -x86_64 "$exe" --check-installation
fi
