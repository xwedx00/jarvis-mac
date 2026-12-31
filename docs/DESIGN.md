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

## The conversation

The user has one conversation, with `main` (Jarvis). It has no sessions to choose from. What Jarvis knows about the user and
the work comes from the memory layer, so the conversation file can start anew at any time (a new one begins after 12,000 tokens or
a night) and nobody notices.

## The board: how agents share work

Agents don't talk in a chat. They work on **issues**, kept in `~/.jarvis/board.db` or an equivalent file with atomic writes.

- `main` writes issues: a title, what "done" means, what it depends on, a priority. The program, not a model, hands them out.
- **Claim:** taking an issue is one atomic step and gives a lease with a number that only goes up. Whoever comes with an old number
  is refused, so a frozen and revived agent can't write over a newer one. A lease of a dead agent ends; a frozen agent keeps its own.
- **Comments** carry progress, questions and results. A question to another agent or to the user puts the issue into `blocked` until it
  is answered. An agent reads only comments that are new for it, cut to their first 60 words; the rest on request.
- **Done needs proof.** An agent proposes a result with evidence (a test that ran, a file, a page that opens). Checks that a program
  can make are made by the program. Then `main` accepts it or sends it back with a comment, at most twice; after that the user decides.
- Every operation carries a key and may be repeated without harm.
- States: `open`, `claimed`, `blocked`, `review`, `done`, `failed`.

## Freezing

- An agent is a transcript file, `~/.jarvis/agents/<id>.jsonl`, its issue and a state. Nothing else. A frozen agent costs no memory:
  the engine's `--kv-dir` holds what the model has read.
- **Priority:** the user's own words, then `main`, then issues by priority, then age. The guard freezes from the bottom and wakes from the top.
- **Scheduler:** when the user speaks, a helper's generation is cancelled and repeated later. Otherwise stay with the agent that is
  loaded, because switching costs a second or more; after 6 turns in a row the longest waiting one gets a turn. Tools of several
  agents run while another agent thinks.
- After a crash or a restart every unfinished agent comes back as `frozen` and goes on by itself when `resume` is on (the default).

## Memory of the Mac: everything runs, the model gives way

The engine can give its memory back while it lives (`POST /v1/memory {"cache_mib": N}` on the engine, applied between two tokens). With
less it answers more slowly, never wrongly. So nothing has to stop when builds and browsers need room.

The guard reads every second: total, available, compressed, swap in use and its growth, macOS pressure (`kern.memorystatus_vm_pressure_level`), the
engine's footprint and that of every tool's process group, and the processor load.

1. **Continuous give and take.** Target: 600 MB available. `next = cache + (available - 600)`, in steps of 128 MB or more, between 260 MB
   (about 2 tokens a second) and the full size. Down at once, up after 5 s of calm and at most 512 MB at a time.
2. **Room before a start.** Before a tool that is known or remembered to be large (its own peak of last time is stored by command), the
   cache shrinks first and the tool starts when the room is there.
3. **Soft limits for tools.** Builds and tests run with a lower priority (`taskpolicy -c utility`, `nice`), with worker counts for this Mac
   (`-j2`, one Playwright worker, `NODE_OPTIONS=--max-old-space-size` from the room there is). Dev servers that nobody used for 5 minutes are
   paused (`SIGSTOP`) and wake up with the next request of a tool or the user.
4. **Hard limits.** When the cache is at its smallest and pressure is still critical: freeze helpers from the lowest priority, then pause
   the largest tool group of the lowest priority, one at a time, each with a reason on the screen. They come back in reverse order.
5. **Last resort: parking.** Only when 1 to 4 are used up, or the user asks: the engine stores its conversation and leaves the memory
   entirely (about 5 s to come back).

- Levels for the screen: `free` (the full cache), `shared` (smaller), `tight` (the smallest), `parked`.
- Every decision is a pure function of readings and history, tested with recorded and invented courses: no flapping, no starving, always
  back to full when the room returns.
- `main` is told in one line when the state changes while it works ("a build runs, you are slow for now"), because it may plan around it.

## Memory of the assistant

Our own, because the hardware is small. Three layers, all plain files the user can read and edit under `~/.jarvis/memory/`:

- `facts.jsonl`: subject, relation, value, since, until, source. A changed fact ends the old one. `core.md`: at most 150 tokens of what always
  matters, in every system text.
- `days/*.md`: what was said and done, word for word, with a full text index.
- Finding costs no model call: words, names, dates and freshness are scored by the program, and at most 4 lines (120 tokens) are put in
  front of a message. The model can ask for more with `recall`.
- Learning happens when the model is idle: it reads the day's talk once and proposes facts; the program refuses doubles and contradictions
  without a date.

## Skills and MCP

Nothing is built in, everything can be connected. A skill is a folder with `SKILL.md` in `~/.jarvis/skills` or `.agents/skills`. MCP servers stand in
`~/.jarvis/mcp.json` in the usual form; they start with the first use and stop after 5 idle minutes. The model sees one line for each and
opens what it needs with the tool `use {name, input?}`: without `input` it gets the instructions or the list of tools with their fields, with `input`
the call is made. So a hundred connected tools cost about as many tokens as their names.

## Tools of an agent

`read`, `write`, `edit`, `run`, `use`, `recall`, `board`, and for helpers `finish`. Short descriptions, under 900 tokens with the system
text. Everything else is a command line program, a skill or an MCP server.

- `read {path, from?, lines?}` at most 400 lines or 16 KB. `write {path, text}`. `edit {path, old, new}`: `old` must occur once.
- `run {command, seconds?}`: `/bin/sh -c`, own process group, output cut to the last 6 KB, 120 s unless asked for more.
- `run` with `keep: true` starts something that stays (a dev server); it gets a name, its output goes to a file, and it ends with Jarvis.
- `board {do: "add"|"list"|"comment"|"accept"|"return", ...}`. A helper has only `comment` (progress, or a question to `main` or the user) and
  `finish {result, evidence, trouble?}`.
- `recall {words}`, and `recall {learn: {subject, relation, value}}` for something the user wants kept.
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
| `POST /answer` | `{ask, yes?, key?, text?, always?}` |
| `GET /board`, `GET /open?ref=` | the issues with their comments; the content of a card's file, diff or log |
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
| `ask` | `ask, id, kind: "allow"\|"choose"\|"tell", title, detail, options: [{key, text, why?}], always, free: bool`. The answer can be clicked, typed or spoken |
| `card` | `id, issue, kind: "result"\|"good"\|"bad"\|"need"\|"info", title, text, open?: {what: "url"\|"file"\|"diff"\|"log", ref}, replaces?`: what the user should see: the finished thing, what went well, what went wrong |
| `issue` | `issue, title, state, by, depends, priority, last` when an issue changes |
| `asked` | `ask, yes` |
| `say` | `n, text, end?` one sentence to speak, in order. `end: true` closes the answer |
| `hush` | stop speaking now |
| `heard` | `text, final` |
| `level` | `who, v` |
| `turn` | `id, read, reused, wrote, read_ms, write_ms` |
| `engine` | `state: "off"\|"starting"\|"ready"\|"reading"\|"writing"\|"parked", agent, cache_mib, why` |
| `memory` | `total, available, swap, pressure, level: "free"\|"shared"\|"tight"\|"parked", engine, cache, tools: [{name, mb, paused}]` in MB, only when something changed |
| `guard` | `level, action, why` |
| `error` | `text, id?` |

## Voice

- Our own local models, English only, that leave the graphics chip to Qwen. The choice and its measurements are in `docs/VOICE.md`.
- Hold a key, or hands-free. Speaking while Jarvis speaks stops it. Jarvis never hears itself.
- Sentence by sentence while the model still writes. Loudness moves the orb. When the model is slow, Jarvis says early and shortly what it is
  doing instead of leaving silence.
- Answers for speech are short. Code, paths and tables go to the screen, never into the voice.
