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
clang: `ZIG=/path/to/zig BLOOD_CC=$PWD/tools/zig/clang blood build ...`. One end-to-end test: `test/e2e.py FILE part_of_its_name`.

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
| `journal`, `jobs` | jobs of helpers: `journal` is pure and decides, `jobs` does what it says |
| `limits` | what a model may not do for ever: talk, repeat itself, call the same tool, say nothing; what a job without `write` is refused |
| `forget` | "forget that" outside the memory: conversations, jobs, outputs, the engine's files |
| `cards` | what the user should see, and what a card opens |
| `mic` | speaking stops the world |
| `remember` | the memory at work: hints, `recall`, learning in quiet moments |
| `balance` | the guard at work: readings, its acts, room before a command starts |
| `engines` | the keeper's news, choosing a model, the hand-over between two models |
| `connected` | news of the plugins |
| `awake`, `checkup` | keeping the Mac awake; `jarvis check` |
| `prompt` | the system text and the tools, under 1,100 tokens |
| `rules`, `shell_words` | what asks every time |
| `fence` | the fence of the system around commands that nobody was asked about |
| `character`, `manner`, `manner_lines` | what Jarvis says by itself, at work and as pure rules |
| `server`, `request`, `events` | HTTP and server-sent events |
| `keeper`, `link`, `reply`, `child` | the engine's process and requests to it |
| `settings`, `system`, `guard`, `models` | settings, calls to the system, memory guard, models |
| `facts`, `days`, `recall` | the memory of the assistant |
| `plugins`, `plugin_*` | plugins: skills, MCP servers, programs |

`test/fake_engine.py` plays the engine, `test/e2e.py` holds the end-to-end tests, `test/measure.py` measures size and memory of a release
binary. Four variables exist only for tests: `JARVIS_TEST_MEMORY` names a file with invented memory readings, `JARVIS_TEST_LEARN_MS` shortens the wait
before learning, `JARVIS_TEST_CAFFEINATE` replaces `caffeinate`, `JARVIS_TEST_PATIENCE_MS` is how long a model may say nothing.

The loop is one thread that never waits. ocb's engine has threads of its own and speaks through two channels; `ocb/engine/helm.blood` is where
our side gives the model to a session, holds one, and carries out tools.
