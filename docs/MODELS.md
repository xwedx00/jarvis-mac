# Models

What runs, how other models come in, and why it is built this way. Written on 31 December 2026. Sizes and checksums were read from
Hugging Face that day. **Nothing here has run on a Mac yet**; what is calculated says so.

## In short

```sh
jarvis models add qwen4 --as big       # 21.8 GB, Qwen 4 35B-A3B
jarvis models add dory --as small      # 2.2 GB, NVIDIA Dory 2.0 4B
jarvis models prepare                  # puts Qwen's most used experts side by side
jarvis models                          # what is there, and which one has which role
```

Any other model, also a fine-tuned Qwen 4:

```sh
jarvis models add owner/name                         # takes the one file, or shows which there are
jarvis models add owner/name:file.gguf --as big      # also with owner/name@revision:file.gguf
jarvis models add https://example.org/model.gguf
jarvis models add ~/Downloads/model.gguf             # stays where it is
jarvis models use NAME --as big|small
jarvis models remove NAME
jarvis models check [--deep]                         # --deep compares the checksums of all files
jarvis models prompt                                 # a text for a coding agent that shall find one for you
```

The same is in the app under Models. For models behind a login set `HF_TOKEN`.

## Which files work

| Kind | Engine | What fits |
|---|---|---|
| Qwen4-35B-A3B and its fine-tuned versions (`qwen4exp`) | ours, `smol-server` | any size: the experts come from the SSD. Types: `engine/docs/memory-and-speed.md` |
| Dory 2.0 (`dory2`) | llama.cpp of pull request 32766 | the whole file has to fit into memory, so about 3 GB with 8 GB |
| everything else that this llama.cpp reads | the same | the same |

Refused with a sentence, for large files after the first 16 MB: other sizes of Qwen 4, files in several parts (`-00001-of-00002`; join them with
`llama-gguf-split --merge`), and files that only belong to a model (`mmproj`, LoRA).

## The large model

| Name | File of bartowski/Qwen4-35B-A3B-GGUF | GB | |
|---|---|---:|---|
| `qwen4` | IQ1_M | 21.8 | the usual one, the only one that anybody measured on an M1 with 8 GB |
| `qwen4-iq2` | IQ2_M | 25.5 | more exact, fewer experts in memory |
| `qwen4-iq3` | IQ3_M | 31.5 | more exact; with 8 GB probably slower, not measured |
| `qwen4-q4` | Q4_K_M | 37.3 | for 16 GB and more |

## The small model: which file

All from JoaoZaokk/NVIDIA-Nemotron-Labs-Dory2.0-4B-LoopSafe-GGUF. Its author measured them against the original (four loops, 60 test prompts, on an NVIDIA card).

| Name | GiB | Same first choice of word as the original | Strict / lenient passes of 60 | Memory with 12,288 / 8,192 tokens (calculated) |
|---|---:|---:|---:|---:|
| **`dory`** | 2.04 | 92.6 % | 53 / 58 | 2.7 / 2.6 GB |
| `dory-2.4` | 2.50 | 96.6 % | 50 / 53 | 3.2 / 3.1 |
| `dory-2.8` | 2.80 | 97.9 % | 53 / 56 | 3.5 / 3.4 |

**The 2.0 GiB file is the default.** Dory works mostly while something is built, and then 800 MB decide whether it fits at all: that is one `next build`. It is also
the fastest, because every byte is read for every token. The larger files are closer to the original, but that didn't show in the 60 prompts. They
make sense with 16 GB, or when Dory works without builds beside it.

### Loops

Dory runs its middle 24 of 52 layers one to four times for each token (`small.loops`). The number is fixed while it is loaded; a change loads it anew.

| Loops | GB read for each token | Tokens a second on an M1, **calculated** | Answer length (NVIDIA) | Time for one answer against 1 loop | SWE-bench Verified (NVIDIA) |
|---:|---:|---:|---:|---:|---:|
| 1 | 2.04 | 12 to 26 | 100 % | 1.00 | 47.1 |
| **2** | 2.86 | 9 to 19 | 66 % | **0.93** | 61.5 |
| 3 | 3.68 | 7 to 15 | 58 % | 1.04 | 64.1 |
| 4 | 4.49 | 5 to 12 | 56 % | 1.23 | 65.5 |

- For the 2.0 GiB file. GB per token: the sizes of the layers from the head of the file, the middle ones counted as often as they run.
- The upper number: 54 GB/s, which is what llama.cpp reaches on an M1 with a usual 7B model (14.15 tokens a second with 3.56 GiB,
  [discussion 4167](https://github.com/ggml-org/llama.cpp/discussions/4167)) out of 68 in theory. The lower one: 36 % of the theory, which is what somebody measured with Dory
  on a Radeon 780M (13.4, 9.1 and 7.1 tokens a second with 1 to 3 loops and a 2.7 GB file, if its memory is DDR5-5600).
- With `dory-2.4` it is 0.81 and with `dory-2.8` 0.72 times as fast.
- Reading a prompt: 60 to 150 tokens a second, calculated from the same two sources. So a hand-over of 1,500 tokens takes 10 to 25 s. When the user waits it has to
  be short, about 400 tokens.

**So 2 loops**: the largest step in quality, and because answers get shorter, one answer is ready even a little sooner than with 1. The same on battery and when every core is busy
(`small.loops_low`): with 1 loop only 2 of 5 tasks with tools were right here. **4** only for a single hard question.

### How it is started

As in [NVIDIA's model card](https://huggingface.co/nvidia/NVIDIA-Nemotron-Labs-Dory2.0-4B-GGUF) for Apple Silicon, with these differences:

- `--override-kv dory2.num_loops=int:2,dory2.recurrent_kv_cache_mode=str:last_loop`. With `last_loop` only the last loop's K/V cache is kept: 24.6 KB for a token instead of
  36.9 with two loops, for almost the same quality (`small.last_loop`).
- 12,288 tokens of context, 8,192 while something is built; one conversation; pieces of 128 tokens.
- Temperature 1.0 and top-p 0.95 are NVIDIA's recommendation. Don't lower them without a test.
- Thinking arrives apart from the answer in `reasoning_content`. Tool calls come in the form of Qwen 3 Coder and are turned into the usual `tool_calls` by llama.cpp.
- **The template is repaired.** The files write `True` and `None` into the history of tool calls where JSON has `true` and `null`. Reported in pull request 32766.
  `jarvis models add` finds the faulty line, writes a repaired copy to `models/NAME.jinja` and starts the model with it. A file without the fault keeps its own template.
- The file is only mapped into memory. macOS can drop it without writing to the swap, but not while it is used: llama.cpp holds it in place for 180 s after the last token. Jarvis says 15
  (`small.keep_loaded_s`, `GGML_METAL_RESIDENCY_KEEP_ALIVE_S`). Read from the source, not tried.

English only. Licence: OpenMDW 1.1, Qwen 4 has Apache 2.0.

## When which one works

Only one is loaded. The guard (`core/src/guard.blood`) decides, the keeper (`core/src/keeper.blood`) does it:

- **Qwen** whenever there is room.
- **Dory** when something is built and Qwen sleeps, or when Qwen has written fewer than `guard.crawl_tokens_s` tokens a second for 20 s, or always during builds with
  `guard.while_building` = `small`. In each case only when there is room for it, because it needs **more** memory than Qwen with its smallest cache (2.7 against 2.1 GB).
- Back to Qwen when the build has ended.

A change: the old one stores its conversation and leaves, the new one loads, and gets a hand-over that the program writes: task, state, open calls, last messages (`Handover.text`).

## Where things are

| | |
|---|---|
| `~/.jarvis/models.json` | the list: name, title, family, file, source, sha256, bytes, engine, args, K/V bytes. `args` are added to the engine's command line and can be edited |
| `~/.jarvis/settings.json` | `model.big` and `model.small`: who has which role |
| `~/.jarvis/models/` | the files; `.part` is an unfinished download and goes on by itself, `.bad` had a wrong checksum |
| `~/.jarvis/kv/NAME/` | Qwen's conversations |
| `~/.jarvis/engine.log` | what the engine said last |

## To change something

`core/src/models.blood`: the known models are the table `KNOWN`, what an architecture needs is `describe`, the command lines are `Model.command`. The core reads the head
of a GGUF file itself, about 60 lines, because the engine and the memory have to be known before anything is loaded.
curl does the downloads: it is on every Mac and can go on where it stopped. Checksums come from Hugging Face's own data for each file.

Tests: `blood test src/models_tests.blood src/keeper_tests.blood` in `core/`, and `python3 core/test/sim_mac.py models PROGRAM` with a stand-in for Hugging Face that breaks connections and sends
wrong bytes.
