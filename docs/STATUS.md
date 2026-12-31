# Status (for whoever continues, person or agent)

31 December 2026, 13:45 Pakistan time. **Nothing has run on a Mac yet:** none was at hand, and GitHub's Macs did not start. Every part is written. The table says how each was tested.
[FIRST-HOUR.md](FIRST-HOUR.md) is the plan for the first real run.

| Part | Where | Tested | Not tested |
|---|---|---|---|
| Engine for Qwen 4 | `engine/` | its own tests on Linux: K/V cache on the SSD, expert store with broken and slow disks, all new kernels run on the processor and compared with the originals; compiles for arm64 macOS against stand-in headers; two hostile reviews | Metal's compiler, speed, quality, any real model. All speeds are calculated |
| Engine for Dory 2.0 | `scripts/build_dory.sh`, NVIDIA's branch of llama.cpp | the same source on Linux with the real model | the Mac build |
| Core | `core/` | about 160 unit tests, 75 end-to-end tests with a stand-in engine; the real Dory on Linux: 8 of 8 tasks with its new instructions put in from outside, then 3 of 4 with them built in, one pass each; two hostile reviews, 30 and 10 findings repaired; 14 MB at most | the fence on macOS, a freeze of hours, Qwen 4 |
| Guard | `core/src/{guard,balance}.blood` | 20 cases and 200 invented days in a simulation, calculation checked twice (`LOAD.md`) | every reading of a real Mac |
| Memory of the assistant | `core/src/{facts,days,recall}.blood` | 440 questions, 61 to 78 % found; five years of talk in 10 ms | learning with Qwen 4 |
| Plugins | `core/src/plugin*.blood`, `plugins/` | all four kinds, crashes, limits, changed files | `mac` with real apps |
| Models, settings | `core/src/{models,settings}.blood` | real downloads from Hugging Face, resuming | Qwen 4 as a whole, `models prepare` |
| Screen | `screen/` | 24 tests in Chromium, five on the real core; contrast measured | WKWebView, the load on an M1's graphics chip |
| App and voices | `app/` | logic on Linux; types checked against the real macOS 15.5 interfaces and both packages before the last changes | building, linking, microphone, echo, AirPods, the Neural Engine |
| Installer | `install.sh`, `scripts/setup.sh`, `uninstall.sh` | from start to end with stand-ins for macOS | a real one |
| GitHub's Macs | `.github/workflows/` | nothing | everything |

## Known gaps

- Two very large reads in one turn can make Jarvis lose the task in the middle.
- When the journal can't be written (full disk), helpers that run already go on without a record.
- A report of a background command is lost if Jarvis restarts right after a new conversation began.
- The fence does not protect `.git/hooks` of repositories below the workspace; `swift build` and `xcodebuild` run without it.
- In `mode` "auto" some commands can't be judged by their words (listed in `core/src/asking_tests.blood`); the fence is what holds them. Until it has run on a Mac, use "ask".
- Dory: in the last run it invented a port number instead of reading the file (`reading` in `core/test/real_model.py`), and a piece of its broken tool call (`<function`) was shown. "Remember this" and summing up a
  file failed once each (with one loop). Check what it says about files. Its thinking is off by default.
- Two tests fail now and then on a busy computer and pass when repeated: "a server over HTTP" (plugins) and one start of the stand-in engine in `e2e_jobs.py`.
- Expert types Q4_0, Q8_0 and F16 of fine-tuned Qwen 4 files work slowly.

- "Be Quiet" in the app's menu also freezes the helpers (`POST /stop`); they go on from the screen.
- When another program holds port 4747 and `~/.jarvis/port` is missing, the app sends that program the token and says that it can't reach the core (`app/mac/Core.swift`, `check`).

Blood compiler for development on Linux: `scripts/get_blood.sh`; `core/README.md` has the rest.
