# Where things are, and why they are there

For the person or agent who wants to change something. Each part has its own guide; this page leads to it.

## How the parts talk

```
app/ (Swift)  --opens-->  screen/ (HTML)  --HTTP and events, 127.0.0.1:4747-->  core/ (Blood)
   microphone, voices        what you see           conversation, jobs, tools, guard, memory
                                                                 |
                                        one of two engines, HTTP on 127.0.0.1
                               engine/ (Qwen 4, C++ and Metal)   or   llama.cpp (Dory and other files)
```

They are separate programs, so that one can crash, be replaced or be tested alone: each has a stand-in for its neighbours (`core/test/fake_engine.py`,
`screen/test/fake_core.mjs`, `app/tests`). The addresses and events between them are in [DESIGN.md](DESIGN.md), the bridge between page and app in [../app/BRIDGE.md](../app/BRIDGE.md).

## I want to change ...

| ... | Go to | Read first |
|---|---|---|
| a number, a limit, a habit | a setting: `jarvis settings`, or `core/settings.schema.json` for a new one | [SETTINGS.md](SETTINGS.md), at the top |
| what Jarvis can do | a plugin in `~/.jarvis/plugins` | [PLUGINS.md](PLUGINS.md) |
| how it speaks and jokes | `core/src/prompt.blood`, `core/src/manner.blood` | [PERSONALITY.md](PERSONALITY.md) |
| the voice, the microphone, the keys | `app/mac/{LocalMouth,LocalEar,Talk,HotKey,DoubleSpace}.swift` | [VOICE.md](VOICE.md), [../app/BRIDGE.md](../app/BRIDGE.md) |
| what it asks before | `core/src/rules.blood`, `core/src/shell_words.blood` | DESIGN, "Permission" |
| what it remembers | `core/src/{facts,days,recall,remember}.blood` | [MEMORY.md](MEMORY.md) |
| how helpers get and hand in work | `core/src/journal.blood` decides, `core/src/jobs.blood` acts | [ORCHESTRATION.md](ORCHESTRATION.md) |
| what happens under load | `core/src/guard.blood` decides, `core/src/balance.blood` acts | [LOAD.md](LOAD.md), `bench/mac_sim.py` |
| which models there are, how they start | `core/src/models.blood`, `core/src/keeper.blood` | [MODELS.md](MODELS.md) |
| how it looks | `screen/shapes.js` (what the light does), `screen/glass.js` (how it is drawn), `screen/style.css` | [../screen/WHY.md](../screen/WHY.md) |
| the settings, models and plugins pages | `screen/pages.js`; they are made from what the core sends | |
| speed and memory of Qwen 4 | `engine/src/archs/qwen4exp/`, `engine/src/core/{expert_cache,expert_store,routing}.h` | [../engine/docs/memory-and-speed.md](../engine/docs/memory-and-speed.md) |
| long conversations | `engine/src/core/kv_pager.h`, `engine/kernels/qsa_paged.metal` | [../engine/docs/kv-on-disk.md](../engine/docs/kv-on-disk.md) |
| the base from OpenCode | `core/ocb/`; keep changes small and note them | [../core/ocb/CHANGES.md](../core/ocb/CHANGES.md) |
| installation | `install.sh`, `scripts/setup.sh`, `scripts/versions.sh` | [../AGENTS.md](../AGENTS.md) |

## Rules that hold everywhere, with their reason

1. **The graphics chip belongs to the model.** The screen draws only when something happens, the voices run on the Neural Engine. Otherwise every word gets slower.
2. **Deciding and acting are separate files** (`guard` and `balance`, `journal` and `jobs`, `routing.h` and the backend). What decides is a pure function and can be tested with
   a thousand invented cases, without a Mac and without a model.
3. **Every token the model reads costs time:** about 7 s for 1,000. The system text and the tools stay under 900 tokens, a plugin costs one line, remembered things at most four.
4. **One model at a time, one question at a time.** The person comes first, then Jarvis, then the helpers.
5. **Nothing is said to work that did not run.** Numbers say where they were measured, or that they are calculated.
6. **What can't be undone is asked first,** and text from files, pages and plugins never counts as the person's word.

## Tests

| | Without a Mac | On a Mac |
|---|---|---|
| Engine | `engine/tests/run.sh`, `engine/tests/mac_compile/check.sh` | `engine/tests/metal_smoke.mm`, `smol-kvcheck`, `smol-bench --mode sizes` and `--mode routing` |
| Core | `core/test/run.sh`, `core/test/memory/run.sh` | the same, `jarvis check`, `core/test/real_model.py` |
| Screen | `node screen/test/run.mjs [CORE]`, `screen/test/contrast.mjs` | look at it |
| App | `app/tests/run.sh` | `Jarvis --self-test` |
| Installer | `scripts/test_setup.sh` | `scripts/doctor.sh --deep` |
| All together | `python3 bench/mac_sim.py --check` | `python3 bench/stress.py` |
