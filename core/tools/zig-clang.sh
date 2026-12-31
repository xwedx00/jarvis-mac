#!/bin/sh
# Stands in for `clang` where there is none: the Clang inside Zig 0.16 or newer (ZIG=path to zig, else the one on PATH).
# Linking for macOS goes through `zig cc`, which brings the stubs of Apple's libSystem along.
ZIG=${ZIG:-zig}
mac= compile=
for a in "$@"; do
    case "$a" in
        --target=*apple-macos*) mac=${a#*macosx} ;;
        -c|-v|--version|-print-*) compile=1 ;;
    esac
done
[ -n "$mac" ] && [ -z "$compile" ] || exec "$ZIG" clang "$@"
n=$#
while [ "$n" -gt 0 ]; do
    a=$1; shift; n=$((n - 1))
    case "$a" in
        --target=*|-F*|-Wl,-x) ;;
        *) set -- "$@" "$a" ;;
    esac
done
exec "$ZIG" cc -target "aarch64-macos.$mac" -s "$@"
