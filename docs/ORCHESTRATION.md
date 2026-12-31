# How agents share work: the comparison

Research of 31 December 2026. Links were read through a summarising tool; check quotes before you repeat them.
One change was made afterwards: helpers can ask `main` and the user while they work, and direct questions between helpers are a setting.

### The options on this Mac

| Option | Evidence | Verdict |
|---|---|---|
| No helpers | Matches or beats teams at [equal thinking tokens](https://arxiv.org/abs/2604.02460) | **Default** |
| Helpers as functions | A lead with helpers: same success as one agent (46%), 3.8 times the turns ([260 configurations](https://arxiv.org/html/2512.08296)) | **Only for long reading and fresh review** |
| Direct messages | Two coding agents lose [about 41%](https://arxiv.org/html/2601.13295) of what one achieves; messages didn't raise success | No |
| Issue board with claims | Solves races between independent workers; here one program hands out all work | No |
| Queue with leases | Same; timed leases also expire while agents are frozen | Keep only the waiting line |
| Blackboard | [PatchBoard](https://arxiv.org/html/2605.29313v1): 45.5k tokens per success against LangGraph's 368k, no single-agent figure | Keep one idea: the program validates every state change |
| Planned graph | Its speed comes largely from parallel calls, which we lack; Cursor found upfront plans too rigid | No |
| Event log with replay | [DBOS](https://docs.dbos.dev/architecture): one write per step; finished steps never rerun | **Yes, underneath** |

### Why this wins

- **Helpers buy accuracy, not speed.** In a [ledger test](https://arxiv.org/abs/2610.06069) with gpt-oss-20b, errors per step rose from 2.7% below 2,000 tokens of context to 11% at 8,000–10,000 and 60% above 30,000. Over 50 steps, fresh contexts with short notes got 18% of final balances right, one long context 4%.
- **Errors spread.** In the 260-configuration study, independent agents amplified errors 17.2 times, a central lead 4.4 times.
- **Products went this way:**
  - [Cursor](https://cursor.com/blog/self-driving-codebases) dropped locks (20 agents did the work of 1–3), then the judge and the integrator. Its workers now only report upwards.
  - [Cognition](https://cognition.com/blog/multi-agents-working) keeps writing single-threaded and uses reviewers with a clean context.
  - Polylane replaced up to 18 agents with one; issues that became pull requests rose from [0.6% to 4.2%](https://www.theneuron.ai/news/polylane-replaced-ai-agent-team-with-one-pull-requests-arrived-faster/) (secondary source, other changes contributed).
- **Each helper costs time here.** I calculate about 22 s of overhead at 25 tokens/s and 150 s at 2 tokens/s. That assumes a 110-token job, a 170-token note, 900 prompt tokens and two 1 s switches. At low speed, writing costs more than reading, so notes must be short.
- **Parallel builds don't need helpers.** One agent can start several background commands.

### What to build

I found nothing that fits. Temporal and DBOS replay workflow code that must stay deterministic; here the transcript already is the workflow. The Blood libraries I found are tiny (7 stars at most, untested). [aevitern](https://github.com/thelastbodhisattva/aevitern) (Rust, 1 star) is closest and worth reading for its replay guards.

**One append-only log**, with `core` as its only writer. One line is one transaction; a torn last line is dropped.
- **Job:** id, parent, text, check, write, state, attempt, priority, note, evidence
- **States:** `queued → running → returned` or `failed`. The screen shows "done" only if the check passed, otherwise "unchecked". Frozen belongs to the agent, not the job.
- **Event:** seq, job, attempt, key, kind, data

**The program does this without the model**
- Starts jobs by priority. A repeated key returns the stored result.
- Gives each start a higher attempt number and refuses writes from older ones. Freezing never ends an attempt.
- Logs each tool call before and after it runs. After a crash, finished calls return their stored result and reads run again. Any other unfinished call is reported as "may have run".
- Runs `check` and stores exit code, last lines and changed files. A failure goes back to the helper twice, then to `main`.
- Allows one writing job per folder at a time, `main` included. Shell commands can bypass this.
- Delivers each result once, bundled into `main`'s next turn.

**Structure:** helpers can't start helpers or message each other. A helper that lacks something ends with a question, and `main` continues it with the answer. So no circle of waiting can form, and `main` stays free to talk.

**Model tools:** two, replacing `board` and `finish`; 630 characters, roughly 160 tokens (estimated, JSON schema extra).

> **helper** (main) `{job, check?, write?, id?}`: Give one bounded job to a helper with an empty context, when it must read much that you won't need again, or to review finished work. Otherwise do it yourself. job: goal, paths, limits, at most 80 words. check: shell command that exits 0 only if the work is right. write: it may change files. id: continue that helper with an answer or correction. Returns at once; the result comes to you. Never poll.
>
> **finish** (helper) `{ok, note}`: End your job. ok=false if it isn't done. note, at most 120 words: result, paths, what you did not do or check, any question. The program then runs the check.

### Five failure tests

1. **Same call twice:** one job, one result.
2. **Crash after every log line,** including a torn one: nothing finished reruns, and no unfinished command is silently repeated.
3. **Freeze for 30 minutes:** the job survives. After a restart, the old attempt's `finish` is refused.
4. **Storm:** five results, each sent four times, cause one `main` turn, and `main` still answers the user meanwhile. Claude Code [delivered messages up to four times](https://github.com/anthropics/claude-code/issues/92244).
5. **False "done":** a missing file, failed check or still-running child process never shows as done. Claude Code had ["verified" work with 7 of 9 checks open](https://github.com/anthropics/claude-code/issues/108493).

### What would prove me wrong

Run 20 tasks on the Mac, half needing over 15,000 tokens of reading, with equal time: no helpers, this design, and a board with comments. Count tasks that pass program checks.
- **The board passes more:** I'm wrong.
- **No helpers does as well on the long tasks:** remove helpers.
- **Qwen4's error rate stays flat up to 12,000 tokens:** the main reason for helpers is gone.
- **More than one job in five needs another helper's knowledge:** add messages.
- **The optional 4B model runs alongside:** two models can then think at once, so test again.

## Limits

- No study used Qwen4, this Mac, or one-request-at-a-time serving. The ledger result is one task with one hosted model.
- I ran no products and watched no demos. Most pages were read through a summarising tool; recheck quotes before publishing.
- No project files were changed.

