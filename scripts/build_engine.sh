#!/usr/bin/env bash
# Builds llama.cpp (only its libraries, for the vocabulary and chat template) and the engine for Qwen 4.
# Result: build/dist/engine/{bin,lib,shaders}, which can be moved anywhere.
set -euo pipefail
cd "$(dirname "$0")/.."; . scripts/versions.sh; PATH=$PWD/.tools/cmake/bin:$PATH:/opt/homebrew/bin
[ "$(uname -sm)" = "Darwin arm64" ] || { echo "STOP: the engine needs a Mac with Apple Silicon."; exit 1; }
command -v cmake >/dev/null || { echo "STOP: cmake is missing: scripts/get_cmake.sh"; exit 1; }
L=$PWD/build/src/llama-$LLAMA_COMMIT; J=${JOBS:-$(sysctl -n hw.perflevel0.logicalcpu 2>/dev/null || echo 4)}
if [ "$(git -C "$L" rev-parse HEAD 2>/dev/null || true)" != "$LLAMA_COMMIT" ]; then
  mkdir -p "$L"; git -C "$L" init -q; git -C "$L" fetch -q --depth 1 "$LLAMA_REPO" "$LLAMA_COMMIT"; git -C "$L" checkout -q -f FETCH_HEAD
fi
# @loader_path: the libraries find each other in whatever folder they lie.
cmake -S "$L" -B "$L/build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON -DCMAKE_INSTALL_RPATH=@loader_path \
  -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_SERVER=OFF -DLLAMA_BUILD_TOOLS=OFF -DLLAMA_CURL=OFF -DLLAMA_OPENSSL=OFF >/dev/null
cmake --build "$L/build" -j"$J" --target llama llama-common ggml
rm -rf build/engine/shaders   # made from llama.cpp's kernels, too: always anew
cmake -S engine -B build/engine -DLLAMA_DIR="$L" >/dev/null
cmake --build build/engine -j"$J"
D=build/dist/engine; rm -rf build/dist/engine; mkdir -p "$D/bin" "$D/lib"
cp build/engine/smol-{server,bench,repack,inspect,kvcheck} "$D/bin/"
cp -R build/engine/shaders "$D/shaders"
cp -RP "$L"/build/bin/*.dylib "$D/lib/"
for b in "$D"/bin/*; do
  otool -l "$b" | sed -n '/LC_RPATH/,/path/s/^ *path \(.*\) (offset [0-9]*)$/\1/p' | sort -u | while read -r r; do install_name_tool -delete_rpath "$r" "$b" 2>/dev/null || true; done
  install_name_tool -add_rpath @executable_path/../lib "$b"; codesign -f -s - "$b"
done
if otool -l "$D"/lib/*.dylib "$D"/bin/* | grep -F "$PWD"; then echo "STOP: a program still points into the build folder"; exit 1; fi
"$D/bin/smol-server" --help >/dev/null || { echo "STOP: the engine does not start"; exit 1; }
echo "Engine built: $PWD/$D"
