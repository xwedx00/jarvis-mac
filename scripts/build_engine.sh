#!/usr/bin/env bash
# Builds llama.cpp (only its libraries, for the vocabulary and chat template) and the engine.
# Result: build/dist/engine/{bin,lib,shaders}, which can be moved anywhere.
set -euo pipefail
cd "$(dirname "$0")/.."; ROOT=$PWD; . scripts/versions.sh
[ "$(uname -sm)" = "Darwin arm64" ] || { echo "The engine needs a Mac with Apple Silicon."; exit 1; }
command -v cmake >/dev/null || { echo "cmake is missing: brew install cmake"; exit 1; }
L=${LLAMA_DIR:-$HOME/ai/llama.cpp}; J=$(sysctl -n hw.perflevel0.logicalcpu 2>/dev/null || echo 4)
if [ ! -d "$L/.git" ]; then mkdir -p "$(dirname "$L")"; git clone -q --shallow-since="$LLAMA_SINCE" "$LLAMA_REPO" "$L"; fi
git -C "$L" checkout -q "$LLAMA_COMMIT"
cmake -S "$L" -B "$L/build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_SERVER=OFF -DLLAMA_BUILD_TOOLS=OFF -DLLAMA_CURL=OFF -DLLAMA_OPENSSL=OFF >/dev/null
cmake --build "$L/build" -j"$J" --target llama llama-common ggml
cmake -S engine -B build/engine -DLLAMA_DIR="$L" >/dev/null
cmake --build build/engine -j"$J"
D=build/dist/engine; rm -rf "$D"; mkdir -p "$D/bin" "$D/lib"
cp build/engine/smol-{server,bench,repack,inspect,kvcheck} "$D/bin/"
cp -R build/engine/shaders "$D/shaders"
cp -RP "$L"/build/bin/*.dylib "$D/lib/"
for b in "$D"/bin/*; do
  otool -l "$b" | awk '/LC_RPATH/{f=1} f&&/ path /{print $2; f=0}' | sort -u | while read -r r; do install_name_tool -delete_rpath "$r" "$b" 2>/dev/null || true; done
  install_name_tool -add_rpath @executable_path/../lib "$b"; codesign -f -s - "$b" 2>/dev/null
done
"$D/bin/smol-server" --help 2>&1 | head -3
echo "Engine built: $ROOT/$D"
