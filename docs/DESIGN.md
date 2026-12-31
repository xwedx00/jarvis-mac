# Design

One program you talk to. One model, Qwen4-35B-A3B, on an 8 GB M1 MacBook Pro. No cloud, no second language model.

```
app/     Mac window (WKWebView) + microphone + voice          the only part that needs macOS frameworks
  |  opens http://127.0.0.1:4747 and passes speech both ways
screen/  the interface: plain HTML, CSS and JavaScript, no build step, no packages
  |  HTTP + server-sent events
core/    `jarvis`, one small Blood program: agents, tools, scheduler, memory guard, engine keeper
  |  OpenAI-style HTTP on 127.0.0.1:8080
engine/  smol-metal with --kv-dir: Qwen 4, experts and context on the SSD, conversations stored on disk
```

## Rules that decide everything

1. **8 GB.** macOS about 3, the engine about 5. Core + screen + app must stay under 250 MB together. No Node, no
   Electron, no Python at run time.
2. **One model, one request at a time.** Agents never think at the same moment. They take turns.
3. **Every token before the first word costs time** (about 7 ms each). System text and tools together stay under 900 tokens.
4. **Append only.** A conversation is only ever extended, byte for byte, so the engine reuses what it has read.
5. **Never freeze the Mac.** When memory gets short the model gives way, not the computer.

## Agents and freezing

- An agent is a transcript file, `~/.jarvis/agents/<id>.jsonl`, and a state. Nothing else. A frozen agent costs no memory:
  its transcript is on disk, and the engine's `--kv-dir` holds what the model has read (`--sessions`).
- `main` is the orchestrator and the voice. It can start helpers with the tool `agent`. While helpers work, `main` is
  frozen in time. Their short reports (at most 200 words) come back as the tool result, and `main` goes on.
- States: `ready` waits for the model, `thinking` the engine reads or thinks, `writing`, `tool` runs a tool, `waiting` for the
  user's yes, `frozen` (by the user, the guard, or because it waits for helpers), `done`, `failed`.
- **Scheduler:** the user's own words come first: a running helper's generation is cancelled and repeated later. Otherwise
  stay with the agent that is loaded, because switching costs a second or more; after 6 turns in a row the longest waiting
  one gets a turn. Tools of several agents may run at the same time as one agent thinks.
- After a crash or a restart every unfinished agent comes back as `frozen` and goes on when the user says so (or by itself
  if `resume` is on).

## The memory guard

Reads every 2 s: total, available, swap in use, macOS pressure level (`kern.memorystatus_vm_pressure_level`: 1, 2 or 4) and the
footprint of the engine and of the tools' process groups.

| Level | When | What happens |
|---|---|---|
| green | pressure 1 and at least 700 MB available | everything runs, up to 6 agents |
| yellow | pressure 2, or under 700 MB available, or swap grew by 200 MB in a minute | no new agents, heavy tools one at a time, and the engine is restarted with the small cache (`--cache-mib 1400` instead of 3264) at the next turn end if yellow lasts 20 s |
| red | pressure 4, or under 300 MB available, or a heavy tool is waiting for room | the engine is **parked**: it ends its turn, stores its conversation, and its process exits. About 5 GB are free. The heavy tool runs. Then the engine comes back (about 5 s) and goes on where it was |

- Parking beats swapping: the experts are on the SSD anyway, so nothing has to be written, and nothing wears out.
- **Heavy tools:** commands that start browsers, `npm`/`pnpm`/`yarn`/`bun install|build|test|dev`, `cargo`, `swift build`,
  `xcodebuild`, `docker`, `playwright`, or anything whose process group passes 600 MB while it runs.
- A tool whose group passes 4 GB, or that grows while the level is red and the engine is already parked, is paused
  (`SIGSTOP`) and the user is asked.
- Going back up needs 30 s of calm, so that nothing flaps.
- The guard's decisions are pure functions of the readings (testable), and each one is an event on the screen with its reason.

## Tools of an agent

`read`, `write`, `edit`, `run`, `agent` (only `main`), `remember`. Six, short descriptions. Everything else is a command line
program or a skill (a folder with `SKILL.md`; only names and one line each go into the prompt).

- `read {path, from?, lines?}` at most 400 lines or 16 KB. `write {path, text}`. `edit {path, old, new}`: `old` must occur once.
- `run {command, seconds?}`: `/bin/sh -c`, own process group, output cut to the last 6 KB, 120 s unless asked for more.
- `agent {name, task}`: several calls in one answer start several helpers.
- `remember {text}`: one line into `~/.jarvis/memory.md`; the last 40 lines are part of the system text of new conversations.
- **Permission:** reading inside the workspace is free. Writing outside the workspace and every `run` ask first, unless the user
  chose "always" for that program in that workspace, or the mode is `auto`. Never free, not even in `auto`: `sudo`, `rm` outside the
  workspace, `git push`, anything that writes under `~/.ssh` or `~/.jarvis`.

## HTTP

Listens on 127.0.0.1:4747 only. Every request needs the token from `~/.jarvis/token` (0600): header `X-Jarvis-Token`, or `?t=` for
`/events` and `/`. Requests with a foreign `Origin` or `Host` are refused.

| | |
|---|---|
| `GET /` and files | the screen |
| `GET /events?t=&since=` | server-sent events, `id:` is `seq`; replays what is newer than `since`, else starts with `hello` |
| `GET /state` | the content of `hello` |
| `GET /agents/<id>` | the transcript as JSON |
| `POST /say` | `{text, to?}` the user speaks or types (to `main` unless told otherwise) |
| `POST /stop` | `{id?}` stop generating and speaking; with `id` end that agent |
| `POST /freeze`, `/thaw` | `{id}` |
| `POST /answer` | `{ask, yes, always?}` |
| `POST /settings` | any of `{mode: "ask"|"auto", voice: bool, workspace, max_agents, resume}` |
| `POST /heard` | `{text, final}` live transcript from the microphone, echoed as event `heard` |
| `POST /level` | `{who: "user"|"jarvis", v: 0..1}` loudness for the orb, not stored, echoed as event `level` |

### Events

`{"seq": 12, "at": 1767170000.123, "type": "...", ...}`

| type | fields |
|---|---|
| `hello` | `version, model, workspace, settings, agents: [{id, parent, name, task, state, why, turns, tokens}], engine, memory, asks` |
| `agent` | the same fields as in `hello.agents`, sent when an agent starts or changes |
| `text` | `id, delta` words of the answer; `think: true` for reasoning |
| `tool` | `id, call, name, args, phase: "start"\|"out"\|"end"`, with `out` (a piece of output), `ok, ms, note` at the end |
| `diff` | `id, call, path, add, del, lines: [[" "\|"+"\|"-", text], ...]` at most 200 lines |
| `ask` | `ask, id, title, detail, always` (what "always" would allow) |
| `asked` | `ask, yes` |
| `say` | `n, text, end?` one sentence to speak, in order. `end: true` closes the answer |
| `hush` | stop speaking now |
| `heard` | `text, final` |
| `level` | `who, v` |
| `turn` | `id, read, reused, wrote, read_ms, write_ms` |
| `engine` | `state: "off"\|"starting"\|"ready"\|"reading"\|"writing"\|"parked", agent, cache_mib, why` |
| `memory` | `total, available, swap, pressure, level, engine, tools` in MB |
| `guard` | `level, action, why` |
| `error` | `text, id?` |

## Voice

- **In:** the Mac's own speech recognition, on the device. Hold a key, or the hands-free mode with the orb. Speaking while Jarvis
  speaks stops it (barge-in).
- **Out:** the best installed voice of the Mac (Premium, then Enhanced, then the default), sentence by sentence while the model
  still writes. Its loudness moves the orb. It needs no memory of ours.
- Answers for speech are short: `main`'s system text says so. Code, paths and tables go to the screen, never into the voice.
