# core

`jarvis-core`: one Blood program with the conversation, the agents, the tools and the engine keeper. `ocb/` is a copy of ocb's engine
([what is different](ocb/CHANGES.md)); `src/` is ours.

## Build, check, test

The compiler is Blood 0.0.28 (`scripts/get_blood.sh`). It needs clang 16 or newer.

```sh
scripts/build_core.sh           # this system: build/dist/jarvis-core
scripts/build_core.sh --mac     # macOS arm64, from Linux too (with Zig 0.16 as clang and linker)
core/test/run.sh                # check, unit tests, end-to-end tests against a fake engine
```

By hand, in `core/`: `blood check`, `blood test [-k NAME]`, `blood build [--dev] jarvis.main -o FILE`, for a Mac `--target macos-arm64`. Without
clang: `ZIG=/path/to/zig BLOOD_CC=$PWD/tools/zig-clang.sh blood build ...`. One end-to-end test: `test/e2e.py FILE part_of_its_name`.

To look at the screen without a model:

```sh
core/test/fake_engine.py --port 8080 &
build/dist/jarvis-core --engine-url http://127.0.0.1:8080 --home /tmp/jarvis --screen screen --print-url
```

## Where things are

| | |
|---|---|
| `main` | start, the loop, `doctor` |
| `core` | the state, events to the screen, the voice |
| `base` | ocb's events into ours, questions, our tools, the scheduler at work |
| `talk`, `agent` | speaking to agents, stopping, freezing, coming back after a restart |
| `prompt` | the system text and the tools, under 900 tokens |
| `rules`, `shell_words` | what asks every time |
| `server`, `request`, `events` | HTTP and server-sent events |
| `keeper`, `link`, `reply`, `child` | the engine's process and requests to it |
| `settings`, `system`, `guard`, `models` | settings, calls to the system, memory guard, models |
| `facts`, `days`, `recall` | the memory of the assistant |

The loop is one thread that never waits. ocb's engine has threads of its own and speaks through two channels; `ocb/engine/helm.blood` is where
our side gives the model to a session, holds one, and carries out tools.
