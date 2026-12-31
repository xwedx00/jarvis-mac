# For the agent who sets this up or works on it

You are looking at a talking assistant that runs completely on one Mac with Apple Silicon and 8 GB. Your job is probably one of these two.

## Set it up

0. It needs macOS 15.6 or newer and Apple's Command Line Tools 26 (`swift --version` says 6.2 or newer). Updating them is the owner's decision; tell them.
1. Run `./install.sh --yes --big none` for everything except a large model: it checks the Mac, builds four programs (about 20 minutes on an M1), fetches the voice
   models and the small language model (together about 2.8 GB) and checks itself. It may be started again at any time and goes on where it stopped.
2. The large model: `jarvis models add bartowski/Qwen4-35B-A3B-GGUF:Qwen4-35B-A3B-IQ1_M.gguf --as big` (21.8 GB), then `jarvis models prepare`. Any other GGUF from
   Hugging Face, an address or a file works the same way: `jarvis models add <repo:file | address | file> --as big`. Fine-tuned Qwen 4 35B-A3B files run in our own
   engine, everything else in llama.cpp. If you have downloaded a file yourself, give its path.
   If the terminal does not find `jarvis`, use `~/.jarvis/bin/jarvis`.
3. Only the owner can do this: agree to Apple's command line tools if a window asks, and at the first start of the app allow the microphone. Tell them before.
4. When a step stops, read the lines after `STOP:`. The whole log is `~/.jarvis/logs/setup.log`. Single steps: `scripts/setup.sh engine|dory|core|app|voice|small|big|pack`.
   Don't work around a failed checksum.
5. `scripts/doctor.sh` shows what is missing and the command that repairs it, `--deep` also speaks, listens and asks the models.
6. Then: open `~/Applications/Jarvis.app`, press space twice and say something.

`./uninstall.sh` moves everything to the Trash and asks before it takes the models or anything personal.

## Work on it

- `docs/REQUIREMENTS.md` is what it must do, `docs/DESIGN.md` how, `docs/STATUS.md` how far it is. Read these three first, then
  **`docs/MAP.md`: which file for which change.** Reasons: `docs/ORCHESTRATION.md`,
  `docs/LOAD.md`, `docs/MEMORY.md`, `docs/VOICE.md`, `docs/MODELS.md`, `docs/SETTINGS.md`.
- `engine/` C++ and Metal: the language model. `core/` Blood: agents, tools, memory, the guard. `screen/` HTML without dependencies. `app/` Swift: window,
  microphone, voice.
- Tests without a Mac: `engine/tests/run.sh`, `core/test/run.sh`, `app/tests/run.sh`,
  `scripts/test_setup.sh`. The core runs on Linux with a stand-in engine.
- Blood is young and your knowledge of it is probably older than the version used here (`scripts/versions.sh`). Its guide lies in
  `.tools/blood/share` after `scripts/get_blood.sh`.
- Rules: only one language model is loaded at a time; the graphics chip belongs to it; the core stays under 15 MB; nothing is said to work that was not run; every number
  in the documents says where it was measured.
