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

## Whose voice it is

**Spencer**, a British man of middle age from Phonon's own catalogue ([gradium/phonon-voices](https://huggingface.co/gradium/phonon-voices), Apache-2.0). The list in the app begins with
Spencer, Reuben, Edwin and Hugh; all of Phonon's other people follow. They already lie in the archive that is downloaded, so none of them costs anything more.

The owner wants the kind of voice that a film butler of a machine has: calm, educated, British, dry, warm underneath. It is not the voice of a real actor, and no copy of one: such a voice
belongs to a person who has not agreed. Phonon can take other voice files too; Jarvis doesn't offer that.

**Consent.** Gradium [writes](https://gradium.ai/blog/how-new-voices-are-chosen) about its catalogue that every voice of the batches described there was made from a written description and not recorded
with an actor. The article names British women of the same catalogue, but not these four men, so for them it is likely and not proven.

### Measured

On 31 December 2026 on a Linux laptop, with Phonon's program 0.10.2 (8-bit weights, on the processor) and Kokoro v1.0 (8-bit, onnxruntime). The same six sentences for each. Nobody has listened: an agent chose
by numbers, and the owner's ear decides. "Melody" is how much the pitch moves, in semitones; "clear" is the share of tone against noise in dB. Whisper base.en understood
every voice; what it wrote differently were numbers, "disc" for "disk", and "bill" for "build" with Spencer and Alfie in one of these samples each.

| Voice | Pitch in Hz | Melody | Words a minute | Pauses in s | Clear | The maker says |
|---|---|---|---|---|---|---|
| **Spencer** | 123 | 3.8 | 182 | 5.2 | 13.5 | light, crisp consonants, slow and patient |
| Reuben | 117 | 3.0 | 188 | 4.2 | 10.4 | confident, upbeat |
| Edwin | 140 | 5.2 | 190 | 4.9 | 11.9 | efficient and firm, sincere |
| Hugh | 139 | 4.3 | 185 | 4.7 | 12.7 | soft and close, attentive |
| Toby | 140 | 3.8 | 191 | 4.6 | 12.5 | sparky, to the point |
| Alfie | 136 | 4.2 | 200 | 3.6 | 10.8 | punchy and forward |
| Teddy | 145 | 5.3 | 189 | 3.1 | 9.9 | sparky, quick |
| Easton (American, the default before) | 139 | 3.6 | 211 | 3.7 | 12.1 | punchy |
| Kokoro bm_george | 136 | 3.0 | 194 | 2.7 | 11.9 | grade C |
| Kokoro bm_lewis | 89 | 3.6 | 191 | 3.2 | 7.3 | grade D+ |
| Kokoro bm_daniel | 121 | 2.4 | 247 | 1.1 | 8.5 | grade D |
| Kokoro bm_fable | 116 | 3.7 | 236 | 0.5 | 8.1 | grade C |

Spencer has the slowest pace, the longest pauses and the clearest tone of the British men, and a moderate melody: enough for irony, too little for advertising. Reuben is the deepest and calmest in
melody, Edwin the liveliest, Hugh the softest.

**Why not Kokoro:** its maker gives its British men the grades C to D+, it needs a second engine and more memory, and it makes a whole sentence before the first sound. Its licence is Apache-2.0, but the model was
trained partly on speech from other companies' voice programs, and nothing says whose voices these are.

### What the app does with it

- **Slightly deeper and slower** (`HouseVoices.tape` in `app/logic/Voices.swift`): the sound is played at 96 % of its speed (Reuben 98 %). That is 0.7 semitones down and 4 % slower and costs nothing,
  because the sound is resampled anyway. Much more sounds like a tape running down.
- **Pauses** (`app/logic/Breath.swift`): Phonon adds about 0.15 s of silence before each sentence and 0.65 s after it. The app shortens them to 0.04 and 0.5 s, so the answer begins a tenth of a second
  earlier and sentences follow each other calmly, without holes. Pauses inside a sentence stay.
- **Pace:** Phonon's own dial for it (`duration_delta`) is fixed when the Core ML files are made, and those of the release have the normal pace. To change it, export them again with
  `--condition duration_delta=0.2`, as Phonon's Swift guide describes.

To hear another one: Settings, "My voice". To change the order or the default: `HouseVoices.chosen`.
