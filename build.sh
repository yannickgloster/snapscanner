#!/bin/bash
# Apple Silicon, macOS 26+, Xcode CLI tools, brew install sane-backends
set -euo pipefail
cd "$(dirname "$0")"
app=build/ScanSnapper.app
lib="$app/Contents/Frameworks"
mkdir -p "$lib" "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
ditto Resources "$app/Contents/Resources"
python3 tools/driver.py
clang -O2 -Wall -I/opt/homebrew/include Sources/button.c "$lib/libsane.1.dylib" -o "$lib/ScanButton"
clang -O2 -Wall Sources/Wireless.c -o "$lib/Wireless"
for helper in ScanButton Wireless; do codesign -fs - "$lib/$helper"; done
swiftc -parse-as-library -module-cache-path build/modules Sources/*.swift -o "$app/Contents/MacOS/Scanner"
codesign --force -s - "$app"
codesign --verify --strict --deep "$app"
