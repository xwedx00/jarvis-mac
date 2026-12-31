# Jarvis for one small Mac

An assistant you talk to, that works for you, and that never leaves your Mac. Made for a 13-inch MacBook Pro with M1 and 8 GB, next to
your builds, your dev servers and your browser. No cloud, no account, no key.

![Jarvis thinks](docs/pictures/thinking.jpg)

The pictures show the real interface with example data.

| It asks | It is done |
|---|---|
| ![A question with three answers](docs/pictures/question.jpg) | ![The finished page with what works and what does not yet](docs/pictures/result.jpg) |

> **State on 31 December 2026: not yet run on a Mac.** Every part is written and tested as far as that works without one: with stand-ins for
> the model, for macOS and for the graphics chip, and with the real small model on Linux. [docs/STATUS.md](docs/STATUS.md) says for each part what was tested and what was not. The first installation on a real Mac
> is a test. Please report what breaks.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/xwedx00/jarvis-mac/main/install.sh | bash
```

It asks which large model you want, checks the Mac, builds the programs (about 20 minutes on an M1), loads the voices and the small model (about 3 GB
together) and tests itself. It needs **macOS 15.6 or newer with the Command Line Tools 26** (Swift 6.2; the installer checks this first), 12 GB of free space, and
about 40 GB with Qwen 4. Do you prefer to let Claude or another agent do it? Give it this
address, it finds its instructions in [AGENTS.md](AGENTS.md).

Then open Jarvis and **press space twice**, or Option-Space anywhere.

## What it does

- **You talk, everything else waits.** The moment the microphone opens, the models and all running work stand still. When you are done, they go on.
- **It works while you do other things.** It reads and writes files, runs programs, starts dev servers, tests its own work, gives side jobs to helpers and
  shows you the finished thing: the page, the file, the picture. With what works, what doesn't yet, and what it needs from you.
- **It gives way.** When a build needs the memory, the model shrinks and goes on slowly. When the build is done, it is fast again.
- **Two models, one at a time.** Qwen 4 (35B) for everything hard. NVIDIA's Dory 2.0 (4B, in the compressed version by JoaoZaokk) when Qwen sleeps or crawls. Any other GGUF file from Hugging Face can take
  either place, fine-tuned versions too: `jarvis models add <address>`.
- **It remembers** what you told it, in plain files you can read, and forgets what you want forgotten.
- **Everything can be changed:** each parameter has a line in the settings with an explanation, and everything beyond the core is a [plugin](docs/PLUGINS.md): skills, MCP
  servers, OpenCode plugins, your own small programs.

## How it fits into 8 GB

| Part | What it is | Why |
|---|---|---|
| [`engine/`](engine/) | C++ and Metal, from [smol-metal](https://github.com/hyperionaidev/smol-metal) | keeps the parts of Qwen 4 that are used most in memory and reads the rest from the SSD; the conversation lies on the SSD too, so a long one costs no memory; gives memory back while it runs |
| [`core/`](core/) | [Blood](https://github.com/anomalyco/blood), on top of [ocb](https://github.com/DanielOu1208/ocb), the port of OpenCode | about 10 MB for the whole harness |
| [`screen/`](screen/) | HTML without any library | draws only when something happens, because the graphics chip belongs to the model |
| [`app/`](app/) | Swift | window, microphone, voices on the Neural Engine |

The calculations and their sources: [memory and load](docs/LOAD.md), [engine](engine/docs/memory-and-speed.md), [voices](docs/VOICE.md),
[models](docs/MODELS.md), [how helpers work together](docs/ORCHESTRATION.md), [memory of the assistant](docs/MEMORY.md).

## Good to know

- It asks before each command and change. You can let it go ahead alone (`mode`): it then still asks before it deletes or writes outside its folder, uses `sudo`, pushes, or
  touches your keys. That second mode is new and has not been tried on a Mac: keep the first one for now.
- It listens on this Mac only (127.0.0.1) and every request needs a key that lies in `~/.jarvis/token`.
- `jarvis --help` in the terminal can do everything the app can. The source lies in `~/.jarvis/source`: `scripts/doctor.sh`
  there finds what is wrong, `./uninstall.sh` moves everything to the Trash, and starting the installer again updates.
- `python3 ~/.jarvis/source/bench/stress.py` shows on your own Mac what happens with three builds at once.

Do you want to change it? [docs/MAP.md](docs/MAP.md) says where everything is and why.

MIT licence. What others made: [NOTICES.md](NOTICES.md).
