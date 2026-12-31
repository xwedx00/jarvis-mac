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

## The base (decided 31 December, 10:50)

`core/ocb/` is a copy of the engine folder of [ocb](https://github.com/DanielOu1208/ocb) (MIT, commit e74da80), the port of OpenCode to Blood:
sessions, tools, permissions, undo, subagents, compaction, skills, own commands, MCP, OpenCode's plugins, `opencode.json`. It is called inside the
process with OpenCode's paths (`engine.serve(setup, calls, out, bell)`), without its terminal screen. Our own parts lie beside it in `core/src/`:
HTTP and events, scheduler and freezing, journal and jobs, guard, engine keeper, models, memory of the assistant, speech, settings. Changes inside
`core/ocb/` are kept small and listed in `core/ocb/CHANGES.md`, so that newer versions can be taken over.

What must differ from OpenCode: a system text and tool descriptions under 900 tokens together (a profile of our own, the original stays selectable), no
titles or summaries asked from the model on the side, one model call at a time through our scheduler, and everything stands still when somebody speaks.

**Plugins.** Everything beyond the base is a plugin of one of four kinds, all in `~/.jarvis/plugins/<name>/` with a `plugin.json` (name, version, what it adds, what it may
do): a skill (text), an MCP server, an OpenCode plugin (JavaScript, runs only when Bun or Node is there), or a program that speaks one JSON line per call.
They start with the first use, stop after 5 idle minutes and can be switched on and off in the settings while running.

## Two models

| | Qwen 4 35B-A3B | Dory 2.0 4B |
|---|---|---|
| Engine | `engine/` (smol-metal, ours) | llama.cpp, branch of NVIDIA's pull request 32766, pinned at c7a2009 |
| File | IQ1_M, 21.8 GB, experts from the SSD | LoopSafe V3, 2.0 or 2.8 GiB, entirely in memory |
| Good at | everything hard, knowledge, long tasks | small tasks, tools, sums, talking while the Mac is busy; English only |
| Costs | about 5 GB, much reading from the SSD | about 2.5 to 3.3 GB, no SSD |

- Only one of them is loaded at a time. A change costs saving the talk, unloading, loading and reading a hand-over of at most 1,500 tokens that the program writes
  (task, state, last messages, open calls), not the model.
- **When Dory takes over** (each a setting): the guard wants Qwen's memory for builds; Qwen is asleep and something small is asked; the user chooses it. **When not:** a task that
  failed once with Dory, other languages, long texts over 8,000 tokens, or a job marked as hard. Qwen checks Dory's changes to files when it is back.
- **Loops** are chosen when Dory is loaded: 2 as the default, 1 when the processor or the battery is short, 4 for a single hard question. Measured by NVIDIA: from one to
  four loops SWE-bench Verified goes from 47.1 to 65.5, and answers get 34 to 44 % shorter.
- The screen always says which model speaks.
- **Models are data:** `~/.jarvis/models.json` lists what is there: name, family (`qwen4moe`, `dory2`, `gguf`), file, source, checksum, engine, options. `jarvis models add|list|use|remove|check|prompt`
  and the same in the app. Any GGUF of the Qwen 4 35B-A3B shape runs in our engine, everything else that llama.cpp can read runs there.

## Speaking stops the world

`POST /mic {open}` from the app. On open, within 50 ms: the scheduler gives no more turns, Qwen's engine holds after the present token (`/v1/memory {"hold": true}`; it must
not be stopped with a signal, because the graphics chip waits for one of its threads), llama.cpp and all tools of agents get `SIGSTOP` by process group. On close or mute: `SIGCONT`
and `hold: false` in reverse order, and what was said becomes the next turn. After 120 s of silence with an open microphone the work goes on by itself.
Dev servers the user is looking at are not stopped (setting).

## The conversation

The user has one conversation, with `main` (Jarvis). It has no sessions to choose from. What Jarvis knows about the user and
the work comes from the memory layer, so the conversation file can start anew at any time (a new one begins after 12,000 tokens or
a night) and nobody notices.

## How agents share work: jobs in a journal

Chosen after comparing eight ways (`docs/ORCHESTRATION.md`). Not an issue board: claims and leases solve races between independent
workers, and here one program hands out all work and one model answers one request at a time. Helpers buy accuracy (a fresh, short
context makes fewer mistakes), not speed, so `main` does the work itself and gives away only long reading, bounded side jobs and
the review of finished work.

- **The journal** `~/.jarvis/journal.jsonl` has one writer, the core. One line is one transaction; a torn last line is dropped.
  Everything about jobs can be rebuilt from it. It is compacted at the start when it is over 5 MB.
- **Job:** `id, parent, text, check, write, state, attempt, priority, note, evidence`. States `queued, running, asking, returned, failed`; the
  screen says "done" only when the check passed, otherwise "unchecked". "Frozen" belongs to the agent, not to the job.
- **Attempt numbers.** Every start gets a higher number and writes of older attempts are refused. Nothing expires by the clock, because a
  freeze may take hours.
- **Every tool call has a key** and is written down before and after it runs. After a crash, finished calls give back their stored result,
  reading runs again, anything else is reported to the model as "may have run" and never silently repeated.
- **Proof.** `finish` makes the program run `check` and store exit code, last lines and changed files. A failure goes back to the helper
  twice, then to `main`.
- **Writing:** one writing job per folder at a time, `main` included.
- **Messages** go through the journal, are delivered exactly once and bundled into the receiver's next turn. A helper can ask `main` or the user and
  waits as `asking`. Asking another job directly is a setting (`helpers.direct_messages`, off): measurements show that it costs more than
  it brings. A question that would close a circle is refused and goes to `main`. At most 10 messages per job.
- `main` never waits: `helper` returns at once and results wake it.
- Tools: `main` has `helper {job, check?, write?, id?}`, a helper has `ask {to, text, options?}` and `finish {ok, note}`:
  - helper: "Give one bounded job to a helper with an empty context, when it must read much that you won't need again, or to review finished
    work. Otherwise do it yourself. job: goal, paths, limits, at most 80 words. check: shell command that exits 0 only if the work is right.
    write: it may change files. id: continue that helper with an answer or correction. Returns at once; the result comes to you. Never poll."
  - finish: "End your job. ok=false if it isn't done. note, at most 120 words: result, paths, what you did not do or check. The program then
    runs the check."
- Tests that must exist: the same call twice; a crash after every single journal line, torn lines included; a freeze of 30 minutes and an old
  attempt that comes back; five results delivered four times each cause one turn of `main`; a false "done" with a missing file, a failing check or a
  child process that still runs.

## Freezing

- An agent is a transcript file, `~/.jarvis/agents/<id>.jsonl`, its job and a state. Nothing else. A frozen agent costs no memory:
  the engine's `--kv-dir` holds what the model has read.
- **Priority:** the user's own words, then `main`, then jobs by priority, then age. The guard freezes from the bottom and wakes from the top.
- **Scheduler:** when the user speaks, a helper's generation is cancelled and repeated later. Otherwise stay with the agent that is
  loaded, because switching costs a second or more; after 6 turns in a row the longest waiting one gets a turn. Tools of several
  agents run while another agent thinks.
- After a crash or a restart every unfinished agent comes back as `frozen` and goes on by itself when `resume` is on (the default).

## Memory of the Mac: everything runs, the model gives way

`docs/LOAD.md` has the calculation, the sources and all thresholds; this is the rule that follows from it. Every number is a setting.

- **The engine can give its memory back while it lives** (`POST /v1/memory {"cache_mib": N}`, applied between two tokens). With less it answers more slowly, never wrongly.
- **The reading that counts** is the room until macOS itself warns, calculated from the compressor's share of the memory that is not wired. "Available memory" says nothing on a Mac.
- **Large or smallest.** Sizes in between bring little, so the guard goes to the smallest size at once and back to full after 10 s of calm.
- **Room is made before** a tool that is known to be large starts. Its last peak is remembered by command. A sudden demand beats every guard that only reacts.
- **Order of the levers:** smaller cache; fewer workers (`cargo -j4`, one Playwright worker, Node's heap); builds in the class `utility` (never background), the engine's thread first;
  a build that does not fit waits for the one before it; idle dev servers are ended and started again when needed; the newest build is paused; a rest after each token; parking the engine.
- **Dory** (see "Two models") takes over when Qwen sleeps, or when Qwen has been slower than 3 tokens a second for 20 s and there is room. The change frees no memory, it brings speed.
- Every decision is a pure function of readings, history and settings, tested with recorded and invented courses. Each one is said on the screen in one sentence, with a way to undo it.
- Levels for the screen: `free`, `shared`, `tight`, `parked`.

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

`read`, `write`, `edit`, `run`, `use`, `recall`, `helper`; helpers have `ask` and `finish` instead of `helper`. Short descriptions, under 900 tokens with the system
text. Everything else is a command line program, a skill or an MCP server.

- `read {path, from?, lines?}` at most 400 lines or 16 KB. `write {path, text}`. `edit {path, old, new}`: `old` must occur once.
- `run {command, seconds?}`: `/bin/sh -c`, own process group, output cut to the last 6 KB, 120 s unless asked for more.
- `run` with `keep: true` starts something that stays (a dev server); it gets a name, its output goes to a file, and it ends with Jarvis.
- `recall {words}`, and `recall {learn: {subject, relation, value}}` for something the user wants kept.
- **Permission:** reading inside the workspace is free. Writing outside the workspace and every `run` ask first, unless the user
  chose "always" for that program in that workspace, or the mode is `auto`. Never free, not even in `auto`: `sudo`, `git
  push`, writing or deleting outside the workspace, and reading or writing `~/.ssh`, `~/.jarvis`, `~/.aws`, `~/.gnupg`, `~/.config/gh`, the
  keychains and the data of browsers. In `auto` everything else outside may be read.
- **Fence:** a command that nobody was asked about runs inside `sandbox-exec` (macOS) or `bwrap` (Linux): it doesn't see those folders,
  and writes only in the workspace (not to `.git/hooks` and `.git/config`), in temporary folders and in the caches of tools. For a job
  without `write` the workspace is read-only. The network stays open. What a yes has allowed runs without it. A command that the fence
  stopped is asked about when it comes again. Where there is no fence, `auto` asks for programs in the command line (`python3 -c`).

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
| `GET /jobs`, `GET /open?ref=` | the jobs with their notes; the content of a card's file, diff or log |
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
| `card` | `id, job, kind: "result"\|"good"\|"bad"\|"need"\|"info", title, text, open?: {what: "url"\|"file"\|"diff"\|"log", ref}, replaces?`: what the user should see: the finished thing, what went well, what went wrong |
| `job` | `job, title, state, by, attempt, priority, last, checked` when a job changes |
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
