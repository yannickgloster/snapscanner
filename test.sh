#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
for test in Tests/*.swift; do
  exe="build/$(basename "$test" .swift)"
  swiftc -parse-as-library -module-cache-path build/modules Sources/{Scanner,Preview,Keychain,Export}.swift "$test" -o "$exe"
  "$exe"
done
