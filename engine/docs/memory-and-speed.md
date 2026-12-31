# Memory, speed and errors (Qwen4)

**State: 31 December 2026. Compiled against stub headers and tested in parts on Linux. It has never run on a Mac.**
Every number says where it comes from.

## What one token costs

40 layers ask for 8 of 256 experts each: 320 experts, 226 MiB (0.71 MiB each). What is not in memory comes from the SSD.
All experts together are 7.2 GiB.

Which of the 320 a token gets, in four words (`--routing`, or `routing` in `POST /v1/memory`, also while an answer runs):

- **exact**: all of them. The answers do not depend on the size of the cache.
- **fast**: only what is in memory, the rest is left out. One command buffer a token, no waiting.
- **balanced**: chosen as in the fast mode, but a missing expert with at least 5% of the token's weight is read.
- **auto** (default): fast while the experts in memory cover at least 95% of the routing weight, exact below 92%, measured over the
  last 50 tokens. Exact for the first 16 tokens or more of every answer and after each change of the size. After every
  fall it waits longer before it tries the fast mode again. For a prompt it decides in each layer of each piece.

"Hits" are counted as the author of the engine did it, but by weight: a missing expert may be replaced by one in memory that is
hardly weaker (0.4 on the router's scale), and that is a hit. In exact mode the engine calculates what the fast mode would
have covered; in fast mode the chip reports it for every layer, in the same command buffer.

**How good is each?** Nothing here was measured with this version. What the author measured on an M1 (`hillclimb/ledger.jsonl`, 192 words of one text):

| Hits | Fast: perplexity (exact 5.3) | With the heaviest missing expert read | Speed of the two |
|---:|---:|---:|---:|
| 91 to 93% | 7.9 to 10.3 | 6.7 to 7.0 | 19 and 9.6 tokens/s |
| 97.5 to 98.4% | 5.1 to 5.9 | 5.2 to 6.1 | 18 to 24 and 12 to 15 |

Between 93 and 97.5% there is no measurement: 95% is a choice. The author read an expert only when it weighed 80% of the heaviest, and
did eight layers again each time. Balanced stops at the router instead (`SMOL_GPU_ROUTE=3` is still the old way). The author's table
says the eighth expert has 8 to 9% of the weight on average, so the limit of 5% leaves out next to nothing: balanced saves
time by the replacements, not by leaving out. From about 10% on it would leave out a quarter of the experts.

Calculated from invented router outputs with the author's spread, 10 to 30% repetition between tokens:

| Cache | Hits | Balanced reads, experts a token (exact) | True weight used: balanced (fast) | Tokens/s: exact | balanced |
|---:|---:|---:|---:|---:|---:|
| 260 MiB | 25 to 34% | 190 to 225 (250 to 270) | 88 to 91% (20 to 24) | 5 to 7 | 6 to 8 |
| 1 GiB | 64 to 79% | 48 to 81 (130 to 180) | 82 to 83% (53 to 66) | 7 to 10 | 12 to 16 |
| 1,680 MiB | 82 to 91% | 24 to 39 (77 to 116) | 84 to 87% (70 to 78) | 10 to 14 | 16 to 20 |
| 2,800 MiB | 94 to 97% | 10 to 15 (36 to 58) | 90 to 92% (85 to 88) | 13 to 18 | 20 to 22 |

"True weight" counts a replacement as missing. For 3,264 MiB in the fast mode, where the author's answers were good, the same calculation
gives 89 to 91%. So balanced should be about as good as that with the full cache, and somewhat worse with a small one.
With 2,800 MiB auto stands at its limit: it may be exact for whole answers. `smol-bench --mode routing` decides.

Exact mode used to be two command buffers a layer, 81 a token. Now it is one: the chip stops at each router, the CPU
chooses, reads and lets it go on. While the chip computes a layer, a few experts of the next one are read already; the guess
is the next router on the present state. A wrong guess changes no answer.

| Cache | Hits | From the SSD | Exact before | Exact now |
|---:|---:|---:|---:|---:|
| 260 MiB | 9 to 53% | 107 to 205 MiB | 3.3 to 4.3 tokens/s | 5.6 to 8.8 |
| 1 GiB | 35 to 66% | 76 to 148 MiB | 3.8 to 4.8 | 7 to 11 |
| 2,800 MiB | 78 to 89% | 26 to 50 MiB | 5.2 to 5.7 | 13 to 17 |

**All of this is calculated.** Hits here are experts that are really there, without replacements. They come from invented traces with the popularity in `hillclimb/calib_report.txt`; the range is
no to 50% repetition from one token to the next. The times use figures the authors of smol-metal measured on an M1 with 8 GB:

- 37 ms a token in the fast mode (27.05 tokens/s), 5.1 tokens/s in the old exact mode with uncompressed weights. That
  leaves about 1.5 ms for each command buffer.
- At most 0.1 ms for each stop inside a command buffer (their test with experts on the CPU: 4 ms for 40).
- SSD: 1.35 GB/s in three pieces for an expert, 1.75 GB/s in one.

Reading ahead is not counted; it can save up to about 20 ms a token. A build that uses the SSD or the memory makes all of it slower.

A pack with all 256 experts instead of 128 is not worth its 3.5 GB: the other half is asked for in about 8% of the cases.

## Measure it

```sh
smol-bench MODEL.gguf --mode routing --cache-mib 2800     # the four words at 2,800, 1,680 and 260 MiB (--sizes A,B,C)
smol-bench MODEL.gguf --mode sizes --cache-mib 2800
```

The first shows for each word and size: tokens/s, perplexity, how often the likeliest next word is that of the exact run,
hits, the share of fast tokens and what was read. Each of the 12 rows starts a new engine, a few minutes in all. `--json FILE` keeps the numbers.

The second decodes the same text at several sizes in the old and the new way, with and without each change, checks that the logits are
the same bits, and times giving memory back. Close other programs first.

## POST /v1/memory

All fields are optional; `GET` only reads. The answer has the state.

| Field | |
|---|---|
| `cache_mib` | size of the expert cache, never above the start. Takes effect between two tokens or two layers of a prompt. Smallest: 64 experts of each kind, about 255 MiB together; above that you get what you ask for |
| `routing` | `exact`, `balanced`, `fast` or `auto`; anything else is refused with 400 |
| `pause_ms` | rest after every token, up to 5,000 |
| `hold` | `true`: stand still, nothing computes and nothing is read. `false`: go on. Ends after 10 minutes |

Only in the answer: `pending` (the size or the routing is not applied yet), `still` (it holds and nothing runs any more), `routing_now`
(`exact`, `balanced` or `fast`: what the next token gets), `exact` (the same as true or false), `hits_pct` (last 50 tokens, `null` until it is known), `filling` (a cache that has
grown is being filled), `footprint_mib`.

## Settings (environment)

| Name | Default | |
|---|---:|---|
| `SMOL_FAST_HITS` | 95 | auto: fast from this share of hits in percent. 101: never |
| `SMOL_FAST_HITS_LOW` | 3 less | auto: exact below this |
| `SMOL_BALANCED_SHARE` | 5 | balanced: a missing expert with this share of the token's weight, in percent, is read. 0: every one |
| `SMOL_READ_AHEAD` | 4 | most experts of the next layer to read ahead, 0 to 8. The engine takes fewer when guesses are wrong or don't fit in the time |
| `SMOL_EVICT_HALF_LIFE` | 0 | which expert has to go: 0 the least used of the 32 oldest; N the least used of all, a use counts half after N tokens |
| `SMOL_SPIN` | 0 | 1: wait for the graphics chip without sleeping. May be faster, keeps a processor core busy |
| `SMOL_EXACT_1CB` | 1 | 0: the old exact mode |
| `SMOL_WARM_PCT` | 82 | how full a cache is made in advance |
| `SMOL_GPU_ROUTE` | by itself | fixes the mode until somebody sends `routing`: 0 exact, 1 fast, 3 the old way to read the heaviest. For tests |

## Which files work

Fine-tuned Qwen4-35B-A3B files in Q2_K to Q6_K, Q4_0, Q8_0, F16 and IQ1_S to IQ4_XS. Anything else is refused at the start with one
sentence: other types, other shapes, missing tensors, a file that is cut off or split in parts. Larger types mean fewer
experts in memory and more to read. Only the IQ1_M file was ever measured. A `.q4pack` belongs to one model file; one from
another file is not used.

Experts stored as Q4_0, Q8_0 or F16 (or gate and up in one tensor) work, but only in the old way with two command buffers a
layer, at any cache size, and always exact. The engine says so at the start.

## When something fails

- **The SSD**: a read is tried again for about 1.5 s, and a file on a volume that came back is opened again. If that does not
  help, the step fails; nothing is computed with old bytes. Experts that take more than 3 s are waited for outside the
  command buffer, and the token is done again, up to five times. For this the exact mode copies 33 MB of state before every
  token; what that costs is not measured.
- **The graphics chip** (too little memory, after sleep): the step fails and the server reads the conversation again, twice at
  most: from the end of the person's last message if a snapshot of that is there, otherwise from the start. When macOS
  refuses the process the chip for good, the server ends with code 70 and has to be started again.
- **The caller goes away**: noticed at every token and between the pieces of a prompt. What was read stays.
