#!/usr/bin/env bash
# Builds llama-server with support for NVIDIA's looped Dory models. Result: build/dist/dory/llama-server
set -euo pipefail
cd "$(dirname "$0")/.."; . scripts/versions.sh; PATH=$PWD/.tools/cmake/bin:$PATH:/opt/homebrew/bin
[ "$(uname -sm)" = "Darwin arm64" ] || { echo "STOP: this needs a Mac with Apple Silicon"; exit 1; }
S=$PWD/build/src/llama-dory-$DORY_COMMIT; J=${JOBS:-$(sysctl -n hw.perflevel0.logicalcpu 2>/dev/null || echo 4)}
if [ "$(git -C "$S" rev-parse HEAD 2>/dev/null || true)" != "$DORY_COMMIT" ]; then
  mkdir -p "$S"; git -C "$S" init -q
  git -C "$S" fetch -q --depth 1 "$DORY_REPO" "$DORY_COMMIT"; git -C "$S" checkout -q -f FETCH_HEAD
fi
cmake -S "$S" -B "$S/build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_BLAS=ON -DGGML_BLAS_VENDOR=Apple -DLLAMA_BUILD_SERVER=ON \
  -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_APP=OFF -DLLAMA_BUILD_UI=OFF -DLLAMA_USE_PREBUILT_UI=OFF \
  -DLLAMA_CURL=OFF -DLLAMA_OPENSSL=OFF >/dev/null
cmake --build "$S/build" --target llama-server -j"$J"
mkdir -p build/dist/dory; cp -f "$S/build/bin/llama-server" build/dist/dory/llama-server
codesign -f -s - build/dist/dory/llama-server
build/dist/dory/llama-server --version
