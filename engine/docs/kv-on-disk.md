# The K/V cache on disk

`--kv-dir DIR` moves Qwen4's context to the SSD. The model still runs from about 5 GB, and the length of the
context no longer decides how much memory it takes.

**State: written and tested on Linux on 31 December 2026. It has never run on a Mac.** `smol-kvcheck` below is the
first thing to run. Nothing changes without `--kv-dir`.

## What it costs

| Tokens | K/V in memory (before) | K/V in memory with `--kv-dir` | On the SSD |
|---:|---:|---:|---:|
| 16,384 | 170 MiB | 175 MiB | up to 0.2 GiB |
| 131,072 | 1.3 GiB | 0.3 GiB | 1.3 GiB |
| 1,048,576 | 10.6 GiB | 0.6 GiB | 10.6 GiB |

These figures are calculated, not measured on a Mac. The memory is the pool (`--kv-pool-mib`, 256 by default) plus
one index key per 4 tokens: 340 bytes a token, 340 MiB at a million.

**Reading a long text is still slow, once.** An M1 reads 115 to 200 tokens a second at short lengths, so a million
tokens take at least an hour and a half to two and a half, and probably several times that.

## How it works

Qwen4 has a small indexer in each of its 10 attention layers. It scores blocks of 4 tokens and lets each new token
read only the best 512 blocks, about 2,050 tokens, however long the text is. smol-metal read everything until now.
This mode uses the indexer as mlx-lm and llama.cpp do, and that's what makes the disk fast enough: most of those
blocks are the same from one token to the next.

1. The GPU writes the new keys and values into the pool and scores all blocks (`kernels/qsa_paged.metal`).
2. It signals an event. A CPU thread picks the best 512, reads the missing ones and signals back (`src/core/kv_pager.h`).
3. The GPU attends to the listed blocks.

Up to 2,048 tokens every block is read and step 2 falls away. Blocks go to the file when the pool fills up or when a
conversation is stored.

## Try it

```sh
cmake --build build -j4

# 1. Is it correct on this Mac? About 5 GB of memory, 1 GB of disk, some minutes.
./build/smol-kvcheck models/Qwen4-35B-A3B-IQ1_M.gguf --kv-dir ~/smol-kv

# 2. Does it find things in a long text?
./build/smol-bench models/Qwen4-35B-A3B-IQ1_M.gguf --mode needle --needle-ctx 65536 --ctx 65536 \
  --cache-mib 2800 --kv-dir ~/smol-kv

# 3. The server
./build/smol-server -m models/Qwen4-35B-A3B-IQ1_M.gguf --alias qwen4 --host 127.0.0.1 --port 8080 \
  --max-ctx 1048576 --cache-mib 2800 --kv-dir ~/smol-kv
```

- **If the Mac swaps** (`sysctl vm.swapusage`), lower `--cache-mib`. At a million tokens the index needs 340 MiB more
  than at the start.
- **`--sessions 6`** (the default) keeps six conversations. Agents that take turns then pay for their own new tokens
  only, and a restart of the server finds them again. Each switch writes about 35 MB plus the new context.
- **The folder holds your conversations, unencrypted.** Keep it private (the engine creates it as 0700) and on the internal
  SSD. Stored conversations fit only the same model file and the same `--max-ctx`.
- On APFS a stored conversation is a clone and takes no extra space until it changes. On other file systems it's a copy.

## Limits

- Qwen4-35B-A3B only, one request at a time.
- 8-bit index keys can pick another block than exact ones when two scores nearly tie. In the CPU test 99.7% of the
  choices were the same.
- Above 2,048 tokens the answers differ from those of the in-memory mode, because that one reads every token. The
  model was trained with the indexer.
- At positions near a million the sine and cosine of the rotation lose precision in 32-bit numbers. mlx-lm has the same
  limit.

## Tests without a Mac

`tests/run.sh` needs g++ 13 or newer:

- `test_kv_pager`: random chunks, choices, rollbacks, snapshots and disk errors against a simple model of the truth
- `test_kernels`: the Metal kernels themselves on a CPU emulator (`tests/msl_cpu.h`), against the original kernels (same
  bits while every block is visible) and against a reference in double precision
- `test_talk_book`: six agents taking turns, restarts, failing disks, a kill while a conversation is stored
- `test_late_token`, `test_server_parts`: experts that come too late, reading again after an error, memory during a hold

## Credits

The idea of keeping a sparse-attention model's cache on the SSD comes from [HorizonKV](https://github.com/ashhart/HKV),
[Merc](https://github.com/ayaangazali/merc) and MFlashKV (arXiv 2612.09588). The code here is new.
