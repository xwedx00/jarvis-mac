# Settings

Every value that can be turned, what it does, where it acts and why it is what it is. For people and for agents. The app shows the same list under
Settings; the "?" beside a setting opens the short form of what stands here.

**Most of the values were never tried on a Mac.** Each section says where its value comes from: measured, calculated, the maker's advice, or chosen by us.

## Change one

Four ways. Only what differs from the usual value is stored, in `~/.jarvis/settings.json`.

- In the app: Settings. A preset at the top sets several at once.
- `jarvis settings set guard.target_mb 1000`, back with `jarvis settings reset guard.target_mb`, all of them with `jarvis settings list`. This is the way for agents.
- `POST /settings` with `{"guard.target_mb": 1000}`; `null` puts the usual value back. The answer says what was refused and what loads a model again.
- By hand in `~/.jarvis/settings.json`. A wrong value counts as not set.

"Counts at once" means within a second or with the next piece of work. The others are options with which a model is started. When that model is loaded, it stores its
conversation, ends and starts again. Changed through `jarvis settings set` or by hand, they count at the next start of the model.

An option of one of the two engines that isn't here can be added for one model: `args` in `~/.jarvis/models.json` goes to the end of its command line, for
example `"args": ["--threads", "4"]`.

## Add one

1. **The core reads it.** Add a line to `TABLE` in `core/src/settings.blood`: key, kind, usual value, range or choices, one sentence. Then use it: `c.set.number("a.b")`, `flag`, `real` or
   `text`. The memory guard gets its values through `Limits` and `limits_of` in `core/src/guard.blood`, the engines through `Model.command` and `Model.environment` in `core/src/models.blood`.
   Keys that begin with `engine.` or `small.` load that model again, except those that `built_in` names (`r.restart = ...`).
2. **The page shows it.** Add an entry to `core/settings.schema.json`, with the same type, usual value and range as in the table. The fields:

   | Field | |
   |---|---|
   | `key`, `group`, `title`, `help` | plain words, spoken by the assistant ("I") |
   | `type`, `default`, `min`, `max`, `step`, `unit`, `choices` | `bool`, `int`, `real`, `text` or `choice`; choices are `{"value", "label"}` |
   | `live`, `restart` | opposites: `restart` is what the core reads, `live` what the page reads |
   | `better`, `worse` | what more of it (or "on") brings and costs |
   | `advanced` | true for what a normal person never needs |
   | `doc` | the section here: `docs/SETTINGS.md#` and the key with `-` for each dot, as `chapter` in `screen/pages.js` looks for it |
   | `where` | the file, a colon, a blank, and a piece of code that stands there word for word |
   | `source` | who says so: measured, calculated, the maker's advice, or chosen by us |

3. **It is explained.** Add a section here, with the key as its heading.
4. **Check:** `python3 core/test/check_settings.py`. It compares the table, the schema, this file and the code.

The long text appears behind the "?" only when this file lies in the screen's folder as `docs/SETTINGS.md`; otherwise the page shows the short fields alone.

A setting without an effect doesn't belong on the page. The schema file has to lie beside the program as `settings.schema.json` (or `JARVIS_SCHEMA` names it). Its entries then replace those of the table;
without it the core works with the table alone.

## Presets

A preset sets its own values and puts everything that any other preset touches back to the usual value. So "Everyday" undoes all of them. No preset touches `mode` or the folder.

| Preset | Sets | Why |
|---|---|---|
| Everyday | nothing | the usual values |
| Best answers | `model.effort` high, `small.loops` 4, Dory thinks before it answers, a new talk after 20,000 tokens | the most that both models can give. An answer may take minutes |
| Quick | no thinking in both models, a new talk after 6,000 tokens, `guard.crawl_tokens_s` 5 | the loops stay at 2: with one loop a whole answer isn't ready sooner (docs/MODELS.md) |
| Room for builds | `guard.while_building` stop, `guard.target_mb` 1200, `max_agents` 2 | no model beside a build gives about 3 GB more room than a slow Qwen. The small model would need more memory, not less |
| Quiet | `voice` off, `max_agents` 2 | nothing is read out, and fewer helpers means fewer questions. Questions before a command still come: that is `mode`, which no preset changes |

## You and me

### mode

**Before I run or change something** · choice, usual `"ask"`, one of `ask`, `auto` · counts at once

Whether a command or a change to a file waits for a yes. It also decides whether the check of a helper's job runs without a question.

- **When:** Use `auto` for work in a folder that is under version control, while you are not at the Mac.
- `ask`: every command that was not allowed for good asks.
- `auto`: everything runs at once, except what `never_free` in `core/src/base.blood` names: `sudo`, `git push`, writing or deleting outside the workspace, and what leads to `~/.ssh`, `~/.jarvis`, `~/.aws`, `~/.gnupg`, `~/.config/gh`, the keychains or the data of browsers. Other files outside the workspace may be read. Commands that nobody was asked about run inside a fence of the system (`core/src/fence.blood`): they see nothing of those folders, write only in the workspace, temporary folders and the caches of tools, and in the workspace not to `.git/hooks` and `.git/config`.
- **Where:** `core/src/base.blood`, `c.set.text("mode") == "auto"`
- **Why this value:** `ask`, because a language model makes mistakes and a deleted file does not come back. Source: chosen by us: docs/DESIGN.md, "Tools of an agent".

### voice

**I say my answers** · bool, usual `true` · counts at once

Whether the core sends the sentences of an answer to the voice. Switched off, I fall silent at once.

- **When:** Switch it off where a voice disturbs.
- Off: answers are only shown.
- On: sentence by sentence while the answer is written.
- **Where:** `core/src/core.blood`, `c.set.flag("voice")`
- **Why this value:** On, because this is an assistant one talks to. Source: the owner's wish: docs/REQUIREMENTS.md, point 1.

### manner.humour

**My humour** · int, usual `2`, from 0 to 3 · counts at once

How much Jarvis jokes: 0 not at all, 1 a dry remark now and then, 2 witty, 3 cheeky. It chooses the sentence about wit in the system text and is the highest level of the lines that the program says by itself.

- **When:** 0 or 1 for a day of concentrated work or with guests in the room.
- More: better company. Answers get a few words longer, and a small model misses more often than a large one.
- When somebody is hurt, sad or in danger there is no joke at any level; files, code and error details never hold one.
- **Where:** `core/src/manner.blood`, `s.number("manner.humour")`
- **Why this value:** 2, because the owner asked for a sophisticated joker (docs/REQUIREMENTS.md, point 20). How it works: docs/PERSONALITY.md.

### manner.address

**What I call you** · text, usual `""` · counts at once

A name or a title that Jarvis uses now and then, for example "Captain". At most 40 bytes on one line.

- Empty: Jarvis uses no name and never guesses one, nor a "sir" or "madam".
- **Where:** `core/src/manner.blood`, `s.text("manner.address")`
- **Why this value:** empty, because only the owner knows how they want to be called. Source: chosen by us: docs/PERSONALITY.md.

### manner.reactions

**I react at once** · bool, usual `true` · counts at once

Small remarks that the program says without the model: that it heard you, why it takes longer, that something is done or has failed, a greeting after a night.

- On: no silence. A model that answers within 0.9 s is not talked over, and no joke comes twice within a day.
- Off: only answers, questions and errors are spoken.
- **Where:** `core/src/manner.blood`, `s.flag("manner.reactions")`
- **Why this value:** on, because the large model may need many seconds for its first word. Source: the owner's wish: docs/REQUIREMENTS.md, point 20.

### workspace

**The folder we work in** · text, usual `""` · counts at once

The folder in which agents start commands and look for files. Plugins that belong to a folder change with it.

- **When:** When you begin to work on another project.
- Empty: `~/Jarvis`, which is made if it is missing.
- A path: has to exist; the whole disk is refused.
- **Where:** `core/src/server.blood`, `c.plugins.move_to`
- **Why this value:** Empty, so that a first start never touches files of yours. Source: chosen by us: docs/DESIGN.md, "Tools of an agent".

### resume

**Go on by myself after a restart** · bool, usual `true` · counts at once

What happens with agents that were at work when the program ended. It is looked at when Jarvis starts.

- **When:** Switch it off when a job must not go on without you.
- Off: they stand frozen until you let them go on.
- On: they go on, and are told that their last command may have run already.
- **Where:** `core/src/talk.blood`, `c.set.flag("resume")`
- **Why this value:** On, because a crash must not cost work. Source: chosen by us: docs/DESIGN.md, "Freezing".

### conversation.new_after_tokens

**Begin a new talk after** · int, usual `12000` tokens, from 2000 to 200000 · counts at once

When the talk has become longer than this, your next words begin a new one. The memory puts what fits in front of them.

- **When:** Raise it for long work on one thing when I lose the thread. Lower it when the first word takes long.
- 2,000: hardly more than the system text and tools (up to 900 tokens) and a few answers.
- Near `engine.context`: the talk no longer fits, and a failed turn begins a new one anyway. The small model keeps less in view (`small.context`).
- **Where:** `core/src/talk.blood`, `conversation.new_after_tokens`
- **Why this value:** 12,000 also fits into the usual view of the small model (12,288). Source: chosen by us: docs/DESIGN.md, "The conversation"; not measured.

### conversation.new_after_hours

**Begin a new talk after a break of** · int, usual `6` hours, from 1 to 168 · counts at once

After so many hours without a word your next words begin a new talk.

- **When:** Raise it when you often come back to the same thing the next day.
- 1: each longer break starts anew.
- 168: only once a week, unless the talk becomes too long before.
- **Where:** `core/src/talk.blood`, `conversation.new_after_hours`
- **Why this value:** 6 hours are a night, but not a lunch break. Source: chosen by us: docs/DESIGN.md, "The conversation" (a night); not measured.

### memory.hint_lines

**Lines from my memory for each of your messages** · int, usual `4`, from 0 to 10 · counts at once · advanced

The most lines from facts and past days that are put in front of a message. When the memory is unsure, there are at most three.

- **When:** Raise it when I keep forgetting what I should know. 0 to work without it.
- 0: I only remember when I look something up with `recall`.
- 10: as many as fit into `memory.hint_tokens`.
- **Where:** `core/src/base.blood`, `memory.hint_lines`
- **Why this value:** 4 short lines say most of what belongs to one question. Source: chosen by us: docs/DESIGN.md, "Memory of the assistant"; not measured.

### memory.hint_tokens

**Room for these lines** · int, usual `120` tokens, from 0 to 500 · counts at once · advanced

The most tokens that the lines from the memory may take together.

- **When:** Raise it together with `memory.hint_lines`.
- 0: no lines at all.
- 500: more than half as much as system text and tools together.
- **Where:** `core/src/base.blood`, `memory.hint_tokens`
- **Why this value:** 120 tokens are read in about a second (7 ms each, docs/DESIGN.md, rule 3). Source: chosen by us: docs/DESIGN.md, "Memory of the assistant"; not measured.

### mic.silence_s

**With an open microphone, go on working after** · int, usual `120` seconds, from 10 to 3600 · counts at once · advanced

When nothing was heard for so long, the model and the commands go on although the microphone is open. The next sound stops them again.

- **When:** Raise it when you like to think in silence.
- 10: a longer pause in a sentence is enough.
- 3,600: a forgotten microphone stops all work for an hour.
- **Where:** `core/src/mic.blood`, `mic.silence_s`
- **Why this value:** 120 s are longer than a pause to think, and short enough for a build that waits. Source: chosen by us: docs/DESIGN.md, "Speaking stops the world".

### system.keep_awake

**Keep the Mac awake while I work** · bool, usual `true` · counts at once

While an agent, a command or a check is at work, the program `caffeinate -i` of macOS runs beside it. It ends 5 s after the last work.

- **When:** Switch it off on battery, when the Mac should sleep in any case.
- Off: the Mac falls asleep after its usual time, also in the middle of a build.
- On: it stays awake until the work is done. Closing the lid still puts it to sleep.
- **Where:** `core/src/awake.blood`, `system.keep_awake`
- **Why this value:** On, because a sleeping Mac builds nothing. Source: chosen by us, not measured.

## Thinking

### model.effort

**How long I think before I answer** · choice, usual `"none"`, one of `none`, `low`, `medium`, `high` · counts at once

Goes with every request to Qwen as `reasoning_effort`. Our engine ends the thinking after about 3,072 (`low`), 4,608 (`medium`) or 6,144 tokens (`high`). The small model has `small.reasoning` instead.

- **When:** Raise it for hard questions and code. Leave it for talking.
- `none`: the answer begins at once.
- `high`: up to 6,144 tokens before the answer. That is about 4 minutes at 27 tokens a second and 25 at 4 (calculated).
- **Where:** `core/src/base.blood`, `c.set.text("model.effort")`
- **Why this value:** `none`, because an answer that is spoken has to come quickly. Read from the code, not tried: `smol_server.mm` compares the word together with its quotation marks, so the model is told "high" for `low` and `medium` as well. Only the limits differ until that is repaired. Source: chosen by us, not measured; the token limits are read from engine/tools/smol_server.mm.

### engine.routing

**How exactly the large model works** · choice, usual `"auto"`, one of `auto`, `exact`, `balanced`, `fast` · counts at once

`--routing`: which experts a token gets. `exact`: all that the model asks for. `fast`: only those in memory, the rest is left out. `balanced`: as fast, but a missing expert with at least 5 % of the token's weight is read. `auto`: fast while the experts in memory cover 95 % of the weight, exact below 92 %. A change reaches the running engine between two tokens (`routing` in `POST /v1/memory`).

- **When:** `exact` when the quality of an answer is in doubt. `balanced` for more speed with nearly the same quality.
- `exact`: nothing is ever left out, and the answers do not depend on the size of the cache. 13 to 18 tokens a second with 2,800 MB (calculated).
- `balanced`: 20 to 22 (calculated).
- `fast`: 27, but worse answers when less than about 95 % is in memory: at 91 to 93 % a perplexity of 7.9 to 10.3 instead of 5.3.
- **Where:** `core/src/keeper.blood`, `engine.routing`; at the start `core/src/models.blood`
- **Why this value:** `auto` is fast only where the author found hardly any loss. Source: speeds calculated, the loss of quality measured by the engine's author on one text, the limit of 95 % is a choice: engine/docs/memory-and-speed.md.

### model.big

**The large model** · text, usual `""` · counts at once · advanced

Which model has the role of the large one. Easier to choose on the page Models or with `jarvis models use NAME --as big`. A change loads it when the large one is in use.

- **When:** When you have more than one large model.
- Empty: the first one in the list that runs in our engine.
- A name that is not in the list: there is no large model.
- **Where:** `core/src/models.blood`, `"model.big"`
- **Why this value:** Empty, so that the first download simply works. Source: docs/MODELS.md, "Where things are".

### model.small

**The small model** · text, usual `""` · counts at once · advanced

The same for the small one: `jarvis models use NAME --as small`.

- **When:** When you try `dory-2.4` or `dory-2.8` beside `dory`.
- Empty: the first one in the list that runs in llama.cpp.
- A name that is not in the list: there is no small model.
- **Where:** `core/src/models.blood`, `"model.small"`
- **Why this value:** Empty, as above. Source: docs/MODELS.md, "Where things are".

## The small model

### small.enabled

**Let the small model help** · bool, usual `true` · counts at once

Whether the guard may load Dory instead of Qwen. Only one of them is loaded at a time.

- **When:** Switch it off when you only want answers of the large model and can wait.
- Off: Qwen works slowly beside a build, or sleeps.
- On: Dory takes over when there is room for it. It needs more memory than Qwen with its smallest cache (about 2.7 against 2.1 GB, calculated), so it brings speed, not room.
- **Where:** `core/src/guard.blood`, `s.flag("small.enabled")`
- **Why this value:** On, as the owner decided. Source: the owner's wish: docs/REQUIREMENTS.md, point 13.

### small.loops

**Loops for each word** · int, usual `2`, from 1 to 4 · counts when Dory is loaded again, which happens at once if it is loaded

How often Dory runs its middle 24 of 52 layers for each token. It is fixed while the model is loaded.

- **When:** 4 for work that has to be right and may take long, 1 when the first word matters most.
- 1: 47.1 of 100 tasks solved, 12 to 26 tokens a second.
- 4: 65.5 solved, 5 to 12 tokens a second. A whole answer takes only 1.23 times as long as with one loop, because it gets shorter.
- **Where:** `core/src/models.blood`, `small.loops`
- **Why this value:** 2 is the largest step in quality (61.5), and a whole answer is ready even a little sooner than with 1 (0.93 times, calculated). Source: measured by NVIDIA (SWE-bench Verified, length of answers); speeds calculated: docs/MODELS.md, "Loops".

### small.loops_low

**Loops on battery or when it is hot** · int, usual `2`, from 1 to 4 · counts when Dory is loaded again, which happens at once if it is loaded

Taken instead of `small.loops` when the Mac runs on battery, is hot, or has its processor at 90 % or more at the moment when Dory is loaded.

- **When:** Lower it to 1 when the battery matters more than getting work done.
- 1: least work for each token, but Dory then often calls its tools in forms of its own.
- 4: no difference to the usual number, because the smaller of the two counts.
- **Where:** `core/src/models.blood`, `small.loops_low`
- **Why this value:** With 1 loop 2 of 5 tasks with tools were right, with 2 loops all 5 (one pass each, on a Linux laptop, 31 December). 1 would read 2.04 GB of memory for each token instead of 2.86 (calculated).

### small.reasoning

**It thinks before it answers** · bool, usual `false` · counts when Dory is loaded again, which happens at once if it is loaded

Starts llama.cpp with `--reasoning on` or `off`.

- **When:** Switch it on for hard questions when time matters less.
- Off: it answers at once.
- On: it thinks first, up to `small.thinking_tokens`.
- **Where:** `core/src/models.blood`, `small.reasoning`
- **Why this value:** Measured on a Linux laptop on 31 December: three easy questions got the same answers with and without, one of them with 163 tokens instead of 4. The maker's own example switches it on; for hard questions that may be better, which was not measured.

### small.thinking_tokens

**It thinks at most for** · int, usual `0` tokens, from 0 to 8192 · counts when Dory is loaded again, which happens at once if it is loaded

`--reasoning-budget` of llama.cpp: after so many tokens the thinking is ended and the answer begins. It only matters with `small.reasoning`.

- **When:** Set 256 to 512 when Dory thinks too long before it speaks.
- 1: hardly any thinking. 0 is the exception and means no limit.
- 8,192: about as much as no limit, two thirds of what it keeps in view.
- **Where:** `core/src/models.blood`, `small.thinking_tokens`
- **Why this value:** 0, because a thought that is cut off can make the answer worse, and nobody has measured where the limit should be. Source: llama.cpp's own usual value (no limit); not measured.

### small.context

**What it keeps in view** · int, usual `12288` tokens, from 2048 to 262144 · counts when Dory is loaded again, which happens at once if it is loaded

The context (`--ctx-size`) of the small model. Never more than the model itself allows.

- **When:** Raise it when tasks fail because the talk is too long for it. Lower it when there is no room for Dory.
- 2,048: not enough for the system text, the tools and a file.
- 262,144: more than 6 GB for the K/V cache alone, which does not fit on 8 GB.
- **Where:** `core/src/models.blood`, `small.context`
- **Why this value:** 12,288 tokens need 2.7 GB in all with the usual file (24.6 KB a token with the last loop only). Source: calculated: docs/MODELS.md, "The small model: which file".

### small.context_building

**What it keeps in view during a build** · int, usual `8192` tokens, from 2048 to 262144 · counts when Dory is loaded again, which happens at once if it is loaded · advanced

Taken instead of `small.context` when Dory is loaded while something is built.

- **When:** Lower it when Dory is refused beside your builds for want of memory.
- 2,048: saves about 150 MB against the usual value, but hardly anything fits.
- As large as `small.context`: no difference.
- **Where:** `core/src/models.blood`, `small.context_building`
- **Why this value:** 8,192 save about 100 MB and still hold a hand-over of 1,500 tokens with room for work. Source: calculated: docs/MODELS.md, "How it is started".

### small.temperature

**Chance in its answers** · real, usual `1.0`, from 0 to 2 · counts when Dory is loaded again, which happens at once if it is loaded · advanced

The temperature with which llama.cpp picks the next word.

- **When:** Only to compare.
- 0: always the likeliest word.
- 2: often nonsense.
- **Where:** `core/src/models.blood`, `small.temperature`
- **Why this value:** 1.0 is NVIDIA's recommendation. Source: the maker's advice: NVIDIA's model card, docs/MODELS.md.

### small.top_p

**Only the likeliest words, up to** · real, usual `0.95`, from 0.05 to 1 · counts when Dory is loaded again, which happens at once if it is loaded · advanced

Words are taken from the likeliest down until their chances add up to this; the rest is never chosen. `--top-k` and `--min-p` are off beside it.

- **When:** Only to compare.
- 0.05: nearly always the likeliest word.
- 1: every word is possible.
- **Where:** `core/src/models.blood`, `small.top_p`
- **Why this value:** 0.95 is NVIDIA's recommendation. Source: the maker's advice: NVIDIA's model card, docs/MODELS.md.

### small.last_loop

**Keep only the last loop in memory** · bool, usual `true` · counts when Dory is loaded again, which happens at once if it is loaded · advanced

`dory2.recurrent_kv_cache_mode`: `last_loop` keeps the K/V cache of the last loop only, `per_loop` one for each loop.

- **When:** Switch it off only to compare quality, with memory to spare.
- Off: 36.9 KB for a token with two loops, more with four.
- On: 24.6 KB for a token whatever the loops.
- **Where:** `core/src/models.blood`, `small.last_loop`
- **Why this value:** On: about 150 MB less with 12,288 tokens and two loops (calculated). Source: the maker's advice, sizes calculated: docs/MODELS.md, "How it is started".

### small.batch

**Tokens it reads at once** · int, usual `128` tokens, from 32 to 4096 · counts when Dory is loaded again, which happens at once if it is loaded · advanced

`--ubatch-size` of llama.cpp. `--batch-size` is the same, but at least 512.

- **When:** Raise it to 256 or 512 when Dory has the Mac to itself.
- 32: least memory, slow reading.
- 4,096: large buffers for little gain (not measured).
- **Where:** `core/src/models.blood`, `small.batch`
- **Why this value:** 128, because Dory mostly works beside builds. llama.cpp itself takes 512. Source: chosen by us to save memory: docs/MODELS.md, "How it is started"; not measured.

### small.keep_loaded_s

**It stays in memory after its last word for** · int, usual `15` seconds, from 1 to 600 · counts when Dory is loaded again, which happens at once if it is loaded · advanced

`GGML_METAL_RESIDENCY_KEEP_ALIVE_S`: so long llama.cpp holds the file of the model in place after it was used.

- **When:** Raise it when you talk with Dory with short breaks and each answer begins late.
- 1: macOS may take the memory almost at once.
- 600: ten minutes, as if it always worked.
- **Where:** `core/src/models.blood`, `small.keep_loaded_s`
- **Why this value:** 15 instead of the 180 of llama.cpp, because Dory works beside builds that want the memory. Source: read from llama.cpp's source, not tried: docs/MODELS.md, "How it is started".

### small.fold_cache_mb

**Memory for earlier talks of it** · int, usual `256` MB, from 0 to 4096 · counts when Dory is loaded again, which happens at once if it is loaded · advanced

`--cache-ram`: memory in which llama.cpp keeps the state of earlier conversations.

- **When:** Raise it when several helpers work with Dory and you see it reading the same again.
- 0: each change of agent reads the whole conversation again.
- 4,096: half of the Mac.
- **Where:** `core/src/models.blood`, `small.fold_cache_mb`
- **Why this value:** 256 MB hold about ten thousand tokens at 24.6 KB each (calculated). Source: chosen by us; llama.cpp takes 8,192 by itself (its own help); not measured.

## Builds and memory

### guard.while_building

**While something large is built, I** · choice, usual `"slow"`, one of `slow`, `small`, `stop`, `never` · counts at once

What gives way during a build.

- **When:** `stop` for very large builds, `small` when you talk a lot while building, `never` when the answers matter more than the build.
- `slow`: Qwen gives its cache away and writes about 4 to 7 tokens a second. `small`: Dory writes 9 to 19, but needs about 600 MB more than Qwen with its smallest cache. `stop`: no model is loaded, about 3 GB more room.
- `never`: nothing changes until macOS swaps in earnest; then the guard acts all the same.
- **Where:** `core/src/guard.blood`, `l.while_building`
- **Why this value:** `slow`: it frees up to 2.5 GB within one token and no model has to be changed. Source: calculated: docs/LOAD.md, results 1 and 7.

### guard.target_mb

**Memory I leave free for your programs** · int, usual `600` MB, from 0 to 4096 · counts at once

The room that the guard keeps until macOS warns. When it gets smaller, Qwen's cache shrinks.

- **When:** Raise it when the Mac stutters while I work, lower it when I am slow although the Mac is quiet.
- 0: a build that grows quickly runs into the swap before the guard has seen it.
- 4,096: Qwen hardly ever gets its fast mode on 8 GB.
- **Where:** `core/src/guard.blood`, `s.number("guard.target_mb")`
- **Why this value:** 600: with a look each second the memory fell by up to 87 MB below the reserve; times 1.9 for the faster Mac and three builds that is 496, and some air. Source: measured on Linux and calculated for the Mac: docs/LOAD.md, "Thresholds for the guard".

### guard.workers

**Workers of a build beside me** · int, usual `4`, from 1 to 16 · counts at once

The most jobs of a build. The build is told through `CARGO_BUILD_JOBS` and `MAKEFLAGS`. The guard takes one for each 750 MB of room.

- **When:** Raise it for small C or Rust projects on a Mac with more memory.
- 1: slow, and the least memory.
- 8 and more: 1.4 GB more in a bad moment; the four slow cores save only about 8 % of the time.
- **Where:** `core/src/guard.blood`, `l.workers`
- **Why this value:** 4, as many as the M1 has fast cores. Source: calculated: docs/LOAD.md, "Which lever helps".

### guard.build_priority

**Builds give way to me** · bool, usual `true` · counts at once

Builds start with `taskpolicy -c utility`. They still use the fast cores.

- **When:** Switch it off when a build matters more than my answers.
- Off: builds and the model have the same right to the cores.
- On: the model goes first.
- **Where:** `core/src/balance.blood`, `guard.build_priority`
- **Why this value:** On: it costs nothing. The class background would make builds about 8 times slower, so it is never used. Source: calculated: docs/LOAD.md, "All cores busy".

### guard.freeze_helpers

**Helpers may stand still when memory is short** · bool, usual `true` · counts at once

When the tool of a helper is paused, the helper is frozen with it.

- **When:** Rarely. It only matters together with `guard.pause_tools`.
- Off: only the tool stands still; its helper waits for it.
- On: the helper is frozen until there is room.
- **Where:** `core/src/guard.blood`, `l.freeze`
- **Why this value:** On. It frees no memory, but keeps new tools from starting (docs/LOAD.md, lever 9). Source: the owner's wish: docs/REQUIREMENTS.md, point 4.

### guard.pause_tools

**The largest program may be paused** · bool, usual `true` · counts at once

In an emergency the guard pauses a running tool, the least important first, and lets it go on when there is room. Also needed for the watch on leaks (`guard.leak_mb`).

- **When:** Switch it off when a tool can not stand being paused, for example because of a connection that times out.
- Off: when macOS swaps, only servers and the model give way, and a leak is not stopped.
- On: at least one tool always goes on.
- **Where:** `core/src/guard.blood`, `l.pause`
- **Why this value:** On, because the Mac must never freeze. Source: calculated: docs/LOAD.md, "Which lever helps", 7.

### guard.server_idle_s

**Pause a dev server nobody uses after** · int, usual `30` seconds, from 5 to 86400 · counts at once · advanced

In an emergency servers that nobody has used for so long are paused, before any other tool.

- **When:** Raise it when a server is paused while you look at its page: a page in your browser does not count as use, only your words to me and my commands do.
- 5: nearly every server.
- 86,400: only one that nobody used for a day.
- **Where:** `core/src/guard.blood`, `l.server_idle_ms`
- **Why this value:** 30 s, because it only counts when memory is already very short, and a server that is not used loses nothing by a pause. Source: chosen by us, not measured.

### guard.disk_mb

**Start nothing large with less free disk than** · int, usual `3000` MB, from 500 to 100000 · counts at once

Below this no large command is started, and Qwen stays at its smallest cache during builds. Below 1,100 MB running builds are paused in any case.

- **When:** Raise it for builds that write many GB.
- 500: the disk can become full in the middle of a build.
- 100,000: on a small disk nothing is ever built.
- **Where:** `core/src/guard.blood`, `l.disk_mb`
- **Why this value:** 3,000: a swap file of 1 GB, about 1 GB of build output, and the stored talks. Source: calculated: docs/LOAD.md, "Thresholds for the guard".

### guard.on

**Watch over the memory of the Mac** · bool, usual `true` · counts at once

The guard as a whole. Switched off, everything that it paused goes on, and Qwen gets all of its cache. No other setting that begins with `guard.` does anything then.

- **When:** Only to measure without it.
- Off: with a fixed cache a build ran out of memory after 10 s in the test.
- On: the same build finished every time.
- **Where:** `core/src/guard.blood`, `if !l.on`
- **Why this value:** On, because the Mac must never freeze. Source: measured on Linux: docs/LOAD.md, results 4 and 5.

### guard.swap_mb_s

**Emergency from this much swapping** · int, usual `50` MB a second, from 5 to 2000 · counts at once · advanced

When macOS writes more than this to the swap each second, the cache goes to its smallest, and after 2 s the guard takes one step after the other: a rest after each token, unused servers, a tool, the model.

- **When:** Raise it when work is paused without need.
- 5: every small burst counts.
- 2,000: near what the SSD can write; the guard then only acts when macOS itself says critical.
- **Where:** `core/src/guard.blood`, `l.swapping`
- **Why this value:** 50 MB of compressed pages are about 100 MB that do not fit, and use up what the SSD may write in a day within 27 minutes. Source: calculated: docs/LOAD.md, "Thresholds for the guard".

### guard.unpack_mb_s

**Emergency from this much unpacking** · int, usual `1000` MB a second, from 50 to 20000 · counts at once · advanced

The same emergency when so much is taken out of compressed memory each second.

- **When:** Raise it when work is paused each time you change between large programs.
- 50: a change of the browser tab can be enough.
- 20,000: switched off in practice.
- **Where:** `core/src/guard.blood`, `l.unpacking`
- **Why this value:** when programs need twice as long as usual, a compressor of 2,000 MB a second gives back 1,000. Source: calculated from an assumed speed, docs/LOAD.md; to be checked on the Mac.

### guard.rest_ms

**My rest after each word in an emergency** · int, usual `50` ms, from 0 to 5000 · counts at once · advanced

The first step of an emergency: Qwen rests so long after each token (`pause_ms` of `/v1/memory`). It ends when the cache may grow again. It does not begin while you wait for an answer.

- **When:** Raise it when the picture of a video call stutters beside a build.
- 0: no rest.
- 5,000: less than one token in five seconds.
- **Where:** `core/src/guard.blood`, `l.rest_ms`
- **Why this value:** 50 ms take 16 % off what Qwen reads from the SSD, and cost it 16 % of its speed. It frees no memory. Source: calculated: docs/LOAD.md, "Which lever helps", 8.

### guard.fast_cache_mib

**Smallest memory for my fast mode** · int, usual `1680` MB, from 260 to 65536 · counts at once · advanced

When the guard would have to make Qwen's cache smaller than this, it takes the smallest size at once. The engine itself goes over to its fast mode by its hits, not by this number (`engine.routing`).

- **When:** When you have measured on your Mac which sizes are worth having (`smol-bench --mode sizes`).
- 260: the cache shrinks step by step.
- Near `engine.cache_mib`: it is either full or at its smallest.
- **Where:** `core/src/guard.blood`, `l.fast_cache`
- **Why this value:** 1,680 MB are 23 % of all experts with the IQ1_M file, where the engine used to change its mode. Newer calculations in engine/docs/memory-and-speed.md give middle sizes more worth, so measure it. Source: calculated from the engine's code: docs/LOAD.md, "The engine".

### guard.smallest_cache_mib

**Smallest memory for the experts of Qwen** · int, usual `260` MB, from 260 to 65536 · counts at once · advanced

The size to which Qwen's cache shrinks when others need the memory.

- **When:** Raise it on a Mac with 16 GB.
- 260: about 4 to 7 tokens a second. The engine keeps about 390 MB in fact.
- As large as `engine.cache_mib`: the cache never shrinks, and only pausing is left.
- **Where:** `core/src/guard.blood`, `guard.smallest_cache_mib`
- **Why this value:** 260 is about the least that the engine can work with (64 experts of each kind). Source: read from the engine and calculated: docs/LOAD.md, "The engine".

### guard.leak_mb

**Take a growing program for a leak from** · int, usual `1500` MB, from 500 to 65536 · counts at once · advanced

A tool that is larger than this and has only grown for 20 s is paused, and you are asked. Builds may become three times as large, known ones twice as large as ever before. Only when the model has no memory left to give.

- **When:** Raise it when you often answer "go on".
- 500: many ordinary tools.
- 65,536: never.
- **Where:** `core/src/guard.blood`, `l.leak_mb`
- **Why this value:** 1,500 is more than most tools of the study need. It asks instead of ending the tool, because one `rustc` may reach 2.3 GB. Source: calculated: docs/LOAD.md, "Thresholds for the guard".

### guard.crawl_tokens_s

**Too slow, so the small model takes over, below** · real, usual `3.0` tokens a second, from 0 to 50 · counts at once · advanced

When Qwen writes fewer tokens a second than this for 20 s during a build, Dory takes over.

- **When:** Raise it to 5 when you talk a lot during builds.
- 0: Qwen stays.
- 50: Dory comes with every build in which Qwen writes for 20 s.
- **Where:** `core/src/guard.blood`, `l.crawl`
- **Why this value:** 3 is about the speed of speech; below it the voice has to wait for words. Source: chosen by us: docs/DESIGN.md, "Memory of the Mac"; Qwen beside builds 2.6 to 4 tokens a second is calculated in docs/LOAD.md.

## Helpers and commands

### max_agents

**Helpers at the same time** · int, usual `6`, from 1 to 32 · counts at once

How many jobs of helpers may be under way at once. The others wait.

- **When:** Lower it when too much happens at once.
- 1: one job after the other.
- 32: every change between them costs a second or more.
- **Where:** `core/src/jobs.blood`, `c.set.number("max_agents")`
- **Why this value:** 6 is a guess. The engine keeps six talks on the SSD (`engine.sessions`), and mine is one of them, so 5 would fit better. Source: chosen by us, not measured; docs/ORCHESTRATION.md: helpers bring accuracy, not speed.

### scheduler.turns_in_a_row

**Turns of one before the next one gets the model** · int, usual `6`, from 1 to 100 · counts at once · advanced

After so many answers of one helper the one that waits longest gets the model. Your own words never wait for this.

- **When:** Raise it when helpers change all the time and little gets done.
- 1: a change after every turn.
- 100: one helper after the other.
- **Where:** `core/src/base.blood`, `scheduler.turns_in_a_row`
- **Why this value:** 6: each change writes about 35 MB and reads the new part of the other talk (engine/docs/kv-on-disk.md). Source: chosen by us: docs/DESIGN.md, "Freezing"; not measured.

### scheduler.most_turns

**I stop a piece of work after** · int, usual `80` turns, from 1 to 1000 · counts at once · advanced

After so many answers of the model without new words for that agent, its work ends with an error.

- **When:** Raise it for large jobs that you leave alone overnight.
- 1: one answer and no work with tools.
- 1,000: practically no limit.
- **Where:** `core/src/base.blood`, `scheduler.most_turns`
- **Why this value:** 80 turns are far more than an ordinary job should need. Source: chosen by us, not measured.

### jobs.check_s

**The check of a job may run for** · int, usual `300` seconds, from 10 to 7200 · counts at once · advanced

When a helper says that it is done, the program runs the check of the job. After so many seconds it is ended.

- **When:** Raise it for projects with slow tests.
- 10: only quick checks pass.
- 7,200: two hours.
- **Where:** `core/src/jobs.blood`, `jobs.check_s`
- **Why this value:** 300 are enough for one build beside the model (a `next build` took up to 127 s on the laptop, docs/LOAD.md). Source: chosen by us, not measured.

### commands.seconds

**A command may take** · int, usual `120` seconds, from 1 to 86400 · counts at once

How long an agent waits for a command. After that it is not ended: it goes on in the background, and the agent gets its turn back.

- **When:** Raise it when builds often go to the background although I should wait for them.
- 1: nearly everything goes to the background.
- 86,400: a day, but never more than `commands.most_seconds`.
- **Where:** `core/src/base.blood`, `commands.seconds`
- **Why this value:** 120, as in OpenCode. Source: the usual value of OpenCode, on which the core is built (core/ocb/engine/shell.blood).

### commands.most_seconds

**The most a command may ask for** · int, usual `1800` seconds, from 1 to 86400 · counts at once · advanced

An agent can ask for more time with a command (`timeout`). It never gets more than this.

- **When:** Raise it for builds that take longer than half an hour.
- 1: every command goes to the background after a second.
- 86,400: a day.
- **Where:** `core/src/base.blood`, `commands.most_seconds`
- **Why this value:** 1,800 instead of 600, because builds take longer beside a model. Source: chosen by us, not measured; OpenCode has 600.

## The engine of Qwen 4

### engine.cache_mib

**Memory for its experts when the Mac is free** · int, usual `2800` MB, from 260 to 65536 · counts when Qwen is loaded again, which happens at once if it is loaded

The largest size of the cache for Qwen's experts (`--cache-mib`). The guard makes it smaller when others need the memory.

- **When:** Lower it when you always have a heavy browser open. Raise it with 16 GB or more.
- 260: 4 to 7 tokens a second (calculated). The engine needs 1.8 GB besides.
- On 8 GB 3,264 leaves only 0.4 GB until macOS warns, and more makes it swap. All experts together are 7,236 MB, more is never used.
- **Where:** `core/src/models.blood`, `engine.cache_mib`
- **Why this value:** 2,800 leaves about 1.1 GB for other programs until macOS warns. The author reached 27 tokens a second with 3,264. Source: measured by the engine's author on an M1 with 8 GB; the room is calculated: docs/LOAD.md, "Thresholds for the guard".

### engine.context

**What the large model keeps in view** · int, usual `32768` tokens, from 2048 to 1048576 · counts when Qwen is loaded again, which happens at once if it is loaded

`--max-ctx`. The base is told the same number. Stored talks fit only the number they were made with.

- **When:** Raise it for work with very long texts, together with `conversation.new_after_tokens`.
- 2,048: too little for the tools and one file.
- 1,048,576: 0.6 GB of memory, 10.6 GB on the SSD, and hours to read it once.
- **Where:** `core/src/models.blood`, `engine.context`
- **Why this value:** 32,768 is far more than a usual talk (12,000), so that a long file still fits. Reading all of it takes 3 to 5 minutes at 115 to 200 tokens a second (calculated). Source: chosen by us; memory calculated: engine/docs/kv-on-disk.md.

### engine.batch

**Tokens it reads at once** · int, usual `512` tokens, from 32 to 4096 · counts when Qwen is loaded again, which happens at once if it is loaded · advanced

`--ubatch`: the pieces in which a prompt is read. A new size of the cache takes effect between two pieces.

- **When:** Lower it to 128 when builds run most of the time.
- 32: slow reading.
- 4,096: large buffers and a long wait before the memory is given back.
- **Where:** `core/src/models.blood`, `engine.batch`
- **Why this value:** 512 is a middle way that nobody has measured. The engine's own usual value is 256. Source: chosen by us; the delay is calculated: docs/LOAD.md, "The engine".

### engine.io_threads

**Threads that read from the SSD** · int, usual `12`, from 1 to 64 · counts when Qwen is loaded again, which happens at once if it is loaded · advanced

`--io-threads`: how many experts are read at the same time.

- **When:** Try 8 when the processor is always busy.
- 1: each expert waits for the one before it.
- 64: many threads that wait.
- **Where:** `core/src/models.blood`, `engine.io_threads`
- **Why this value:** 12 is also the engine's own usual value. Source: measured by the engine's author: engine/hillclimb/THEORY.md (1.60 GB/s with 8 to 12 threads).

### engine.read_ahead

**Experts it reads ahead** · int, usual `4`, from 0 to 8 · counts when Qwen is loaded again, which happens at once if it is loaded · advanced

`SMOL_READ_AHEAD`: the most experts of the next layer that are read while the chip computes the present one. Only in the exact mode. The engine takes fewer when its guesses are wrong.

- **When:** Set it to 0 to see whether reading ahead helps on your Mac.
- 0: nothing is read ahead.
- 8: as many as a layer uses.
- **Where:** `core/src/models.blood`, `engine.read_ahead`
- **Why this value:** 4 can save up to about 20 ms a token. Source: the engine's own usual value; the gain is calculated: engine/docs/memory-and-speed.md.

### engine.spin

**Wait for the graphics chip without sleeping** · bool, usual `false` · counts when Qwen is loaded again, which happens at once if it is loaded · advanced

`SMOL_SPIN`: in the exact mode the processor asks the chip again and again whether it is ready, instead of sleeping.

- **When:** Try it when no builds run and Qwen is slow with a small cache.
- Off: the thread sleeps and is woken up.
- On: one core is always at 100 % while Qwen writes.
- **Where:** `core/src/models.blood`, `engine.spin`
- **Why this value:** Off, because builds need the cores. Source: the engine's own usual value: engine/docs/memory-and-speed.md; not measured.

### engine.kv_pool_mib

**Memory for our talk** · int, usual `256` MB, from 64 to 4096 · counts when Qwen is loaded again, which happens at once if it is loaded · advanced

`--kv-pool-mib`: the part of the conversation's K/V cache that stays in memory.

- **When:** Raise it for talks of more than 100,000 tokens, with memory to spare.
- 64: more reading from the SSD in long talks.
- 4,096: half of the Mac for something the SSD does well.
- **Where:** `core/src/models.blood`, `engine.kv_pool_mib`
- **Why this value:** 256 MB hold about 24,000 tokens (10,880 bytes each, calculated), twice a usual talk. Source: the engine's own usual value; calculated: engine/docs/kv-on-disk.md.

### engine.sessions

**Talks it keeps on the SSD** · int, usual `6`, from 0 to 64 · counts when Qwen is loaded again, which happens at once if it is loaded · advanced

`--sessions`: how many conversations are kept in `~/.jarvis/kv/`.

- **When:** Raise it together with `max_agents`.
- 0: every change between agents, and every restart, reads everything again.
- 64: up to about 0.35 GB for each talk of 32,768 tokens.
- **Where:** `core/src/models.blood`, `engine.sessions`
- **Why this value:** 6 are me and five helpers. Source: the engine's own usual value: engine/docs/kv-on-disk.md.

### engine.ready_s

**Give up when a model has not loaded after** · int, usual `180` seconds, from 10 to 3600 · counts at once · advanced

How long a model may take from its start to its first answer. Counts for both models from the next start on.

- **When:** Raise it for a file on a slow external disk.
- 10: too short, also for the usual files.
- 3,600: a model that hangs stays unnoticed for an hour.
- **Where:** `core/src/keeper.blood`, `engine.ready_s`
- **Why this value:** 180 is far more than a start should take, so that it only strikes when something hangs. Source: chosen by us, not measured.

## In the window of the app

These belong to the Mac app, not to the core. They are kept in the app's own settings and changed through `app/BRIDGE.md`.

| What | Usual | Where |
|---|---|---|
| My voice, how quickly I speak | the best one, 1 | `setVoice` in `app/mac/Talk.swift`; on the page under "This window". Our own voice has only one speed |
| Listen all the time | off | `setHandsFree` in `app/mac/Talk.swift`; on the page |
| Keep the microphone ready (`standby`) | off, because macOS then shows its orange dot | `app/mac/Talk.swift`; **not on the page**, see below |
| The keys: ⌥Space to talk, ⌃⌥M to mute | fixed | `app/mac/HotKey.swift` |
| Space twice | within 350 ms | `app/mac/DoubleSpace.swift` |
| The pause that ends a sentence | 0.9 s, 0.35 s when the model hears that the sentence is finished, at most 2 s | `app/logic/TurnDetector.swift` |
| Speech models leave the memory | after 10 minutes without use | `Idle` in `app/mac/Local.swift` |

## Not connected yet

Values that would be worth a setting. None of the lines were tried. When one is connected, move it to its group above.

In the core:

- `helpers.direct_messages`, off: helpers may write to each other. The tool `ask` of a helper only knows `main` and `user` (`tools_of` in `core/src/prompt.blood`, `ask_to` in `core/src/jobs.blood` and `core/src/journal.blood`). It has to be built first and is not in the table.
- `memory.learn_after_s`: 300, from 30 to 86400: after so much quiet I read the day's talk and learn from it. In `core/src/remember.blood`, `tend_memory`: compare with `c.number_or("memory.learn_after_s", 300) * 1000` instead of `c.learn_after`, unless `JARVIS_TEST_LEARN_MS` is set.
- `memory.question_fit`: 0.35, from 0 to 1, and `memory.statement_fit`, 0.72: how well a line from the memory has to fit to a question, and to anything else. In `core/src/base.blood`, `write_base`, two more fields of `MemoryLimits`: `question: c.set.real("memory.question_fit"), statement: c.set.real("memory.statement_fit")`.
- `plugins.idle_s`: 300, from 10 to 86400: a plugin ends after so long without use. `plugins.start_s`, 30, from 5 to 600: how long it may take to start. `plugins.result_lines`, 150, and `plugins.result_bytes`, 6000: how much of a result the model reads. In `core/src/main.blood`, where `Plugins.open` is called: `PluginLimits { idle_ms: p.set.number("plugins.idle_s") * 1000, start_ms: p.set.number("plugins.start_s") * 1000, lines: p.set.number("plugins.result_lines"), bytes: p.set.number("plugins.result_bytes") }`. They then count from the next start of Jarvis.

In the app and on the screen:

- Standby: a line in `here()` of `screen/pages.js`, below "Listen all the time":
  `line('Keep the microphone ready', 'Not even a word spoken with the key is cut. macOS shows its orange dot then.', control({key: 'standby', type: 'bool', title: 'Keep the microphone ready'}, !!V.standby, on => api.native({do: 'standby', on}))[0]);`
- The pause that ends a sentence: `voice.pause_s`, 0.9, from 0.4 to 3. In `event` of `app/mac/Talk.swift` add `case "settings":` (and the same in `hello`), read the value and set `detector.pause`;
  `setHandsFree` makes a new `TurnDetector()` and has to set it again.

## For tests only

Not on the page, because a wrong value makes answers worse without anybody noticing, or because they only help with measuring.

**Our engine**, environment, read in `engine/src/archs/qwen4exp/qwen4exp_backend.mm`; explained in `engine/docs/memory-and-speed.md`:

| Name | Usual | |
|---|---|---|
| `SMOL_FAST_HITS`, `SMOL_FAST_HITS_LOW` | 95, 3 less | from which share of hits on `engine.routing` = `auto` is fast, and below which it is exact again |
| `SMOL_BALANCED_SHARE` | 5 | which missing experts `balanced` reads |
| `SMOL_EVICT_HALF_LIFE` | 0 | which expert has to leave the cache |
| `SMOL_WARM_PCT` | 82 | how full the cache is made in advance |
| `SMOL_EXACT_1CB`, `SMOL_GPU_ROUTE` | 1, by itself | the old ways, to compare |

All other names that begin with `SMOL_` are experiments of the engine's author (kernels, data types, reading of prompts, profiles). Names that begin with `INK_` belong to another
family of models; of those the server reads `INK_CTX`, `INK_UB`, `INK_CACHE_MIB`, `INK_IO_THREADS`, `INK_MODEL` and `INK_SHADER_DIR` as usual values, and our options overrule them.
`POST /v1/memory` takes `cache_mib`, `pause_ms`, `hold` and `routing` while the engine runs. The guard and the microphone use it all the time, so what somebody sends by hand doesn't last.

**llama.cpp**, fixed in `Model.command` of `core/src/models.blood`. Checked against its help at commit c7a2009:

| Option | |
|---|---|
| `-ngl 999`, `--flash-attn on` | everything on the graphics chip |
| `--parallel 1` | one model answers one request at a time |
| `--fit off`, `--no-context-shift` | it neither changes its own limits nor forgets the beginning silently |
| `--ctx-checkpoints 4` | instead of 32: each snapshot takes memory |
| `--jinja`, `--reasoning-format deepseek` | needed for tools, and so that thinking arrives apart from the answer |
| `--top-k 0`, `--min-p 0`, `--repeat-penalty 1` | off, so that only NVIDIA's two values count. By itself llama.cpp would use top-k 40 and min-p 0.05 |

**The core:** `JARVIS_TEST_MEMORY`, `JARVIS_TEST_LEARN_MS`, `JARVIS_TEST_CAFFEINATE`, `JARVIS_HF`, `JARVIS_SCHEMA`.

**Fixed numbers of the guard**, in `core/src/guard.blood` and `core/src/system.blood`, with their reasons in docs/LOAD.md: a look every second and every 250 ms while tools run, 10 s of calm before
the cache grows, at most six changes a minute, below 1,100 MB of free disk builds are paused (`DISK_FULL_MB`), 460 MB that macOS keeps (`KEPT_MB`). They belong together; whoever changes one should
run `core/test/sim_mac_tests.blood`.
