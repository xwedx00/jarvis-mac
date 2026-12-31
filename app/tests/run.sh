#!/bin/sh
# Tests of the logic that needs no Mac. Uses the compiler from the path, or the one unpacked in .tools/swift.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
local=$here/../../.tools/swift/usr
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
if command -v swiftc >/dev/null; then
    swiftc -swift-version 5 "$here"/../logic/*.swift "$here/main.swift" -o "$out/tests"
    "$out/tests"
else
    LD_LIBRARY_PATH=$local/lib "$local/bin/swiftc" -swift-version 5 "$here"/../logic/*.swift "$here/main.swift" -o "$out/tests"
    LD_LIBRARY_PATH=$local/lib/swift/linux "$out/tests"
fi
if command -v node >/dev/null; then node "$here/double-space.js"; fi
