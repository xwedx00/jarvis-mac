# Memory, speed and errors (Qwen4)

**State: 31 December 2026. Compiled against stub headers and tested in parts on Linux. It has never run on a Mac.**
Every number says where it comes from.

## What one token costs

40 layers ask for 8 of 256 experts each: 320 experts, 226 MiB (0.71 MiB each). What is not in memory comes from the SSD.
All experts together are 7.2 GiB.

Two modes:

- **fast**: the graphics chip chooses among the experts in memory and leaves out the rest. One command buffer a token.
- **exact**: every expert the model asks for is read. The answers do not depend on the size of the cache.

The engine is exact while less than 23% of all experts are in memory (1,680 MiB with the IQ1_M file), or less than 60% of
the starting size. It looks at what is really there, so it is also exact in the first seconds after growing.

Exact mode used to be two command buffers a layer, 81 a token. Now it is one: the chip stops at each router, the CPU
chooses, reads and lets it go on. While the chip computes a layer, a few experts of the next one are read already; the guess
is the next router on the present state. A wrong guess changes no answer.

| Cache | Hits | From the SSD | Exact before | Exact now |
|---:|---:|---:|---:|---:|
| 260 MiB | 9 to 53% | 107 to 205 MiB | 3.3 to 4.3 tokens/s | 5.6 to 8.8 |
| 1 GiB | 35 to 66% | 76 to 148 MiB | 3.8 to 4.8 | 7 to 11 |
| 2,800 MiB | 78 to 89% | 26 to 50 MiB | 5.2 to 5.7 | 13 to 17 |

**All of this is calculated.** The hits come from invented traces with the popularity in `hillclimb/calib_report.txt`; the range is
no to 50% repetition from one token to the next. The times use figures the authors of smol-metal measured on an M1 with 8 GB:

- 37 ms a token in the fast mode (27.05 tokens/s), 5.1 tokens/s in the old exact mode with uncompressed weights. That
  leaves about 1.5 ms for each command buffer.
- At most 0.1 ms for each stop inside a command buffer (their test with experts on the CPU: 4 ms for 40).
- SSD: 1.35 GB/s in three pieces for an expert, 1.75 GB/s in one.

Reading ahead is not counted; it can save up to about 20 ms a token. A build that uses the SSD or the memory makes all of it slower.

A pack with all 256 experts instead of 128 is not worth its 3.5 GB: the other half is asked for in about 8% of the cases.

## Measure it

```sh
smol-bench MODEL.gguf --mode sizes --cache-mib 2800
```

Decodes the same text at several sizes in the old and the new way, with and without each change, checks that the logits are
the same bits, and times giving memory back. Close other programs first.

## POST /v1/memory

All fields are optional; `GET` only reads. The answer has the state.

| Field | |
|---|---|
| `cache_mib` | size of the expert cache, never above the start. Takes effect between two tokens or two layers of a prompt. Smallest: 64 experts of each kind, about 50 MiB a kind |
| `pause_ms` | rest after every token, up to 5,000 |
| `hold` | `true`: stand still, nothing computes and nothing is read. `false`: go on. Ends after 10 minutes |

Only in the answer: `pending` (the size is not applied yet), `still` (it holds and nothing runs any more), `exact`, `filling` (a cache that has
grown is being filled), `footprint_mib`.

## Settings (environment)

| Name | Default | |
|---|---:|---|
| `SMOL_FAST_MIN_MIB` | 23% of the experts | with less than this in memory the engine is exact. Very large: always exact |
| `SMOL_READ_AHEAD` | 4 | most experts of the next layer to read ahead, 0 to 8. The engine takes fewer when guesses are wrong or don't fit in the time |
| `SMOL_EVICT_HALF_LIFE` | 0 | which expert has to go: 0 the least used of the 32 oldest; N the least used of all, a use counts half after N tokens |
| `SMOL_SPIN` | 0 | 1: wait for the graphics chip without sleeping. May be faster, keeps a processor core busy |
| `SMOL_EXACT_1CB` | 1 | 0: the old exact mode |
| `SMOL_WARM_PCT` | 82 | how full a cache is made in advance |
| `SMOL_GPU_ROUTE` | by itself | fixes the mode at any size: 0 exact, 1 fast, 3 fast but the most important experts are read. For tests |

## Which files work

Fine-tuned Qwen4-35B-A3B files in Q2_K to Q6_K, Q4_0, Q8_0, F16 and IQ1_S to IQ4_XS. Anything else is refused at the start with one
sentence: other types, other shapes, missing tensors, a file that is cut off or split in parts. Larger types mean fewer
experts in memory and more to read. Only the IQ1_M file was ever measured. A `.q4pack` belongs to one model file; one from
another file is not used.

Experts stored as Q4_0, Q8_0 or F16 (or gate and up in one tensor) work, but only in the old way with two command buffers a
layer, at any cache size: neither mode above applies. The engine says so at the start.

## When something fails

- **The SSD**: a read is tried again for about 1.5 s, and a file on a volume that came back is opened again. If that does not
  help, the step fails; nothing is computed with old bytes. Experts that take more than 3 s are waited for outside the
  command buffer, and the token is done again, up to five times. For this the exact mode copies 33 MB of state before every
  token; what that costs is not measured.
- **The graphics chip** (too little memory, after sleep): the step fails and the server reads the conversation again, twice at
  most: from the end of the person's last message if a snapshot of that is there, otherwise from the start. When macOS
  refuses the process the chip for good, the server ends with code 70 and has to be started again.
- **The caller goes away**: noticed at every token and between the pieces of a prompt. What was read stays.
