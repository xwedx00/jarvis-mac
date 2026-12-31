# For the agent who sets this up or works on it

You are looking at a talking assistant that runs completely on one Mac with Apple Silicon and 8 GB. Your job is probably one of these two.

## Set it up

1. Run `scripts/setup.sh`. It checks the Mac, builds the engine, the core and the app, downloads the model (21.8 GB) and ends with
   `scripts/doctor.sh`. It can be started again at any time and skips what is done. Single steps: `scripts/setup.sh check|engine|core|app|model|pack`.
2. The download takes longest. Start it in the background and look at the size of `~/.jarvis/models/*.part` now and then.
3. Things only the owner can do: `xcode-select --install` (a window opens), and at the first start of the app the questions of macOS
   about the microphone. Tell them before the window appears.
4. If a step stops, read its last lines. `STOP:` is followed by the reason and what to do. Don't work around a failed checksum.
5. When `scripts/doctor.sh` shows no `FAIL`, open `~/Applications/Jarvis.app`, press Option-Space and say something.

To remove everything: quit Jarvis, delete `~/Applications/Jarvis.app` and `~/.jarvis`. The latter holds the owner's conversations and what the assistant
remembers, so ask first.

## Work on it

- `docs/REQUIREMENTS.md` is what it must do, `docs/DESIGN.md` how, `docs/STATUS.md` how far it is. Read these three first.
- `engine/` C++ and Metal: the language model. `core/` Blood: agents, tools, memory, the guard. `screen/` HTML without dependencies. `app/` Swift: window,
  microphone, voice.
- Tests without a Mac: `engine/tests/run.sh`, `core/test/run.sh`, `app/tests/run.sh`. The core runs on Linux with a stand-in engine.
- Blood is young and your knowledge of it is probably older than the version used here (`scripts/versions.sh`). Its guide lies in
  `.tools/blood/share` after `scripts/get_blood.sh`.
- Rules: one language model; the graphics chip belongs to it; the core stays under 15 MB; nothing is said to work that was not run; every number
  in the documents says where it was measured.
