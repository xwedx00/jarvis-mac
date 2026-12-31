# The exact versions everything was built with. Change them only together with a full test.
LLAMA_REPO=https://github.com/ggml-org/llama.cpp
LLAMA_COMMIT=cbaade73f34790b5c1df0127cb878bc1bc81e974
LLAMA_SINCE=2026-12-20
BLOOD_VERSION=0.0.28
MODEL_REPO=bartowski/Qwen4-35B-A3B-GGUF
MODEL_FILE=Qwen4-35B-A3B-IQ1_M.gguf
MODEL_BYTES=21796426016
MODEL_SHA256=a16b8c95fb3d27e26b787297d681d128304bc9b0a99c5e38ea22d2bcae123e28
BLOOD_SHA256_MACOS=67037f4b13d6e8eacfd9f320dac2a02f9f6fe393263bed06d02ba281db2d9ee1
# llama.cpp with NVIDIA's Dory 2.0 (pull request ggml-org/llama.cpp#32766), the revision NVIDIA's model card names
DORY_REPO=https://github.com/shan18/llama.cpp
DORY_COMMIT=c7a2009584dce855eb7dece379010e89f1ceb521
SMALL_MODEL="JoaoZaokk/NVIDIA-Nemotron-Labs-Dory2.0-4B-LoopSafe-GGUF:Dory2.0-4B-LoopSafeV3-2p0GB.gguf"
BIG_MODEL="$MODEL_REPO:$MODEL_FILE"
