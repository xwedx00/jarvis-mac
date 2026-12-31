# Voice: what we use and why

English only, on the Neural Engine and a little CPU, so that the graphics chip stays with Qwen. macOS 15 or newer. Chosen on 31 December 2026.

| Job | Model | Package | Size | Measured |
|---|---|---|---|---|
| Speech out | Phonon 31M (Gradium, Apache-2.0) | `gradium-ai/xn-ptts` 0.10.2, product `ptts`, `phonon-31m-en-coreml.zip` from that release | 95 MB | blind arena of Artificial Analysis 1106 (Kokoro 1062, Chatterbox 1024); first sound 16 to 37 ms on an iPhone 16 Pro by its maker |
| Speech in | Parakeet TDT 0.6B v2 (NVIDIA, CC-BY-4.0) | `FluidInference/FluidAudio` 0.18.8 (Apache-2.0) | 464 MB | 2.1 % word errors on LibriSpeech clean; about 68 ms for a short command on an M1 Max by a user |
| Is somebody speaking | Silero VAD 6.2.1 (MIT) | FluidAudio | 1 MB | about 1078 times real time on an M1 Air |
| Is the sentence finished | Smart Turn 3.2 (BSD-2) | `aufklarer/Smart-Turn-v3.2-CoreML`, plain CoreML | 17 MB | 92.9 % right; 3.5 ms on an M5 Pro |
| Echo | Apple's voice processing | `setVoiceProcessingEnabled(true)` | 0 | |

Second choices: Kokoro (`mattmireles/kokoro-coreml`, 95 ms and 134 MB for 3 s of sound on an M1 mini, `KOKORO_HYBRID_GENERATOR=0` keeps it off
the graphics chip), Parakeet EOU 120M for real streaming, Apple's own voices until the models are there.

**Not measured yet:** all of this on an M1 with 8 GB beside the running language model. The memory of Parakeet is stated between 66 MB while working and 800 MB at its
peak (loading), so it is loaded when the Mac has room.

VoiceStudio, the well-known "local ElevenLabs", is a large studio program under AGPL-3.0, and the weights of its standard voice OmniVoice are not free for
commercial use. Of the engines it lists, Pocket TTS is the one that fits 8 GB. Phonon is built on Pocket TTS and did better in the blind arena, so we use Phonon directly.
