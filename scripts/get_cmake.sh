#!/usr/bin/env bash
# cmake for Macs without Homebrew, from its makers, into .tools/cmake.
set -euo pipefail
cd "$(dirname "$0")/.."; V=4.5.2; F=cmake-$V-macos-universal; U=https://github.com/Kitware/CMake/releases/download/v$V
mkdir -p .tools/get; cd .tools/get
curl -fsSL --retry 5 -O "$U/$F.tar.gz"; curl -fsSL --retry 5 -O "$U/cmake-$V-SHA-256.txt"
grep " $F.tar.gz\$" "cmake-$V-SHA-256.txt" | shasum -a 256 -c -
tar -xzf "$F.tar.gz"; ln -sfn "get/$F/CMake.app/Contents" ../cmake; ../cmake/bin/cmake --version
