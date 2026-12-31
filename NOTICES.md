# What others made

| Part | Made by | Licence | How it is used |
|---|---|---|---|
| [smol-metal](https://github.com/hyperionaidev/smol-metal) at `be998fb` | hyperionaidev | MIT, see `engine/LICENSE` | `engine/` is a changed copy |
| [llama.cpp](https://github.com/ggml-org/llama.cpp) | ggml authors | MIT | fetched while building, for the vocabulary and chat template |
| [Qwen4-35B-A3B](https://huggingface.co/Qwen) as [GGUF by bartowski](https://huggingface.co/bartowski/Qwen4-35B-A3B-GGUF) | Alibaba Qwen team | Apache-2.0 | downloaded by `scripts/setup.sh` |
| [HorizonKV](https://github.com/ashhart/HKV) | ashhart | MIT | the idea of keeping the K/V cache on the SSD; no code taken |
| [ocb](https://github.com/DanielOu1208/ocb) at `e74da80` | ocb contributors | MIT, see `core/ocb/LICENSE` | `core/ocb/` is a changed copy of its engine, itself a port of [OpenCode](https://github.com/anomalyco/opencode) (MIT) |
| Dory 2.0 4B, [GGUF by JoaoZaokk](https://huggingface.co/JoaoZaokk/NVIDIA-Nemotron-Labs-Dory2.0-4B-LoopSafe-GGUF) | NVIDIA | OpenMDW-1.1 | the small model, downloaded by the installer |
| [Blood](https://github.com/anomalyco/blood) | anomalyco | MIT | compiler for `core/` |
| [Phonon](https://github.com/gradium-ai/xn-ptts) | Gradium | Apache-2.0 | speech out; the voices Spencer, Reuben, Edwin and Hugh are from its [catalogue](https://huggingface.co/gradium/phonon-voices), Apache-2.0 too |
| [FluidAudio](https://github.com/FluidInference/FluidAudio) | FluidInference | Apache-2.0 | speech in, detection of speech |
| Parakeet TDT 0.6B v2 | NVIDIA | CC-BY-4.0 | speech in |
| Silero VAD | Silero team | MIT | detection of speech |
| Smart Turn 3.2 | Pipecat | BSD-2 | end of a sentence |
