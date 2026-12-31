# Load: what this Mac can carry

How the assistant behaves on a 13-inch MacBook Pro M1 (8 GB, 4 fast and 4 slow cores, 8-core GPU) when builds, browsers and Qwen 4 want
the memory at the same time. Written on 31 December 2026 and attacked the same day by a second reader, who recalculated it, opened the sources
and changed what was wrong; the list is at the end. **Nothing here was measured on our own Mac.**

Every figure carries a letter:

- **[M]** measured by somebody on a Mac, or read from the source code of macOS, with a link. **[Mx]** is the same, but only seen in the excerpt of a search, not on the page.
- **[L]** measured on 31 December on a Linux laptop (i5-10310U, NVMe), in memory groups of at most 1.5 GB.
- **[C]** calculated from such figures, the calculation is given. **[A]** assumed, because nothing was found.

The calculation is a program: `python3 bench/mac_sim.py` (`--room`, `--speed`, `--check`, `--case link --policy proposed --trace`, `--one-buffer`,
`--set mac.ratio=1.5`). Its numbers are in `bench/cases.json`: 20 cases, 3 policies.

## The results first

1. **The engine has two speeds.** About 27 tokens a second while at least 1.7 GB of experts are in memory, a few below that. How few depends on which
   exact mode the engine uses: the older one gives 3.6 to 4.8 [C, from a measured 5.10], the one that became the default at 11:02 today is calculated at 5.8 to 9.7 and
   has never run. In the older one a whole gigabyte between 0.4 and 1.6 GB buys less than one token a second, in the newer one almost 3.
2. **With the full cache (2,800 MiB) there is room for about 1.1 GB** of programs beside macOS until macOS warns, 1.3 GB until it swaps. With the smallest cache in use
   (388 MiB) it is 4.2 and 4.9 GB, with a parked engine 7.2 and 8.1 GB [C]. Builds take twice as long already from 3.1, 4.9 and 6.5 GB, so the last two "until swap"
   figures are not usable room.
3. **"Available memory" is not the reading to steer by.** macOS compresses long before it falls, and it holds back 37 % of the uncompressed memory for files [M]. What it
   reads then depends on how many files are in use. The room until the kernel's own warning can be calculated from the same call.
4. **A fixed cache loses.** In the test here the group ran out of memory 10 s after a real `next build` started. With a cache that gives way the same build
   finished every time [L].
5. **A sudden demand beats every guard that only reacts.** On Linux without swap 850 MB within a second were enough [L]. On the Mac the compressor takes that; the calculation
   puts the edge near 3 GB within half a second (0.6 GiB swapped) [C]. Room made before the start is the only thing that helps.
6. **Builds must not go into the background class.** That makes them 6 to 8 times slower on an M1 [C], so they hold their memory that much longer, and measurements on an M4 say the
   same work then disturbs a language model more, not less [M]. `core/src/system.blood` does exactly this today (`set_calm`).
7. **Changing to Dory frees no memory.** It needs 2.5 to 3.3 GB, Qwen with its smallest cache 2.2 GB [C].
8. **The first version of the rules flapped, starved and missed leaks** when it was given harder cases: a cache that grew and was thrown away every 22 s, a build that waited
   for ever behind `tsc --watch`, leaks in a known tool or in jumps, an engine that could be parked only once, and an emergency for memory that macOS merely put away. The
   thresholds below are the corrected ones.

## The machine

| What | Figure | |
|---|---|---|
| Memory bandwidth | 68.25 GB/s in theory, one fast core reads 58 GB/s | [Mx] AnandTech's M1 review; its address now leads to a forum's front page, so it can't be checked any more |
| | GPU reads 51.0 GB/s, 4 fast cores 60.1, both together 63.4; the 68.25 stands there as well | [M] `engine/hillclimb/THEORY.md`, an 8 GB M1 |
| SSD in a row, 256 GB | reads 2,900 MB/s, writes 2,215; second source 2,798 and 2,194 | [M] [Notebookcheck](https://www.notebookcheck.net/M2-MacBook-Pro-13-with-256-GB-storage-has-a-33-50-slower-SSD-than-its-M1-equivalent.631793.0.html) |
| SSD in a row, 512 GB | reads 2,850 to 2,950 MB/s, writes about 3,400 (M1 Air, screenshots of users) | [Mx] [MacRumors](https://forums.macrumors.com/threads/recent-m1-macbook-air-with-slower-ssd.2349295); the page refused both readers (403) |
| | M1 mini "500 GB": 3.1 and 2.9 GB/s with 10 GB files | [M] [Eclectic Light](https://eclecticlight.co/2020/12/12/how-fast-is-the-ssd-inside-an-m1-mac/) |
| | the engine's author read 1.52 GB/s in a row past the file cache, in pieces of 4 MiB with one thread | [M] `THEORY.md` |
| Random, 650 KB blocks | 1.60 GB/s with 8 to 12 threads; one piece of 660 KB 1.75, three pieces of 220 KB 1.35 | [M] `THEORY.md`; the size of that SSD isn't stated |
| Random, 4 KB, one at a time | reads 63 MB/s, writes 39 on "an M1" | [Mx] a post on MacRumors; the excerpt didn't say in which thread or for which size. A second search found only writes (30 to 35 MB/s) |
| Random, 16 KB, one at a time | about 230 MB/s: 65 µs of waiting (from the line above) and 5.6 µs of transfer | [C]; no measurement found |
| Endurance | Apple states nothing. "At least 600 times the capacity" is a rule of thumb: 154 TB for 256 GB, 307 TB for 512 GB | not a measurement: the author of [Eclectic Light](https://eclecticlight.co/2022/12/02/tracking-swap-space-is-it-wearing-out-your-ssd/) says it in a reply under the article, for a 1 TB SSD |
| | one M1 with 256 GB showed 1 % used after 12.3 TB written | [Mx] Apple's forum, thread 252532855; the address now leads to Apple's support front page |
| Slow core against fast core | 0.27 to 0.35 at full clock [Mx]; 0.12 to 0.24 in the background class, at 0.8 to 1.6 GHz | [M] for the second: [Eclectic Light](https://eclecticlight.co/2021/12/07/comparing-performance-of-m1-chips-4-icestorm/), from its five pairs of slopes |

**What macOS itself takes.** No clean measurement for 8 GB was found. The best bound comes from the engine: its author ran it with 5,009 to 5,438 MiB on an 8 GB M1 and
writes "keep it at 5,200 or below to avoid swap", so everything else fitted into 2.8 to 3.2 GB [C]. The calculation uses 1,300 MiB fixed ("wired"), 700 in use,
900 rarely used [A], and 250 for Jarvis itself. An idle 24 GB Mac has 2,564 MiB wired [[M]](https://discuss.elastic.co/t/metricbeat-system-memory-on-macos-arm64-free-and-inactive-memory-under-reported-4x-page-size-hard-coded-to-4-kib/391670).

### How macOS handles a shortage

From the kernel's source, main branch, read on 31 December by both readers:
[memorystatus_notify.md](https://github.com/apple-oss-distributions/xnu/blob/main/doc/vm/memorystatus_notify.md),
[memorystatus_kills.md](https://github.com/apple-oss-distributions/xnu/blob/main/doc/vm/memorystatus_kills.md),
[vm_compressor.c](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/vm/vm_compressor.c),
[vm_pageout.c](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/vm/vm_pageout.c). All [M].

Let `U` be all memory that isn't wired (active + inactive + free + speculative + compressor), and `K` what the compressor occupies.

| It happens | when `K` is more than | and ends below |
|---|---|---|
| Warning (`kern.memorystatus_vm_pressure_level` = 2) | 50 % of `U` | 40 % |
| Swapping to the SSD begins | 60 % of `U` | |
| Critical (4) | 65.7 % of `U`, or no space is left for the compressor | 60 % |

- **The kernel keeps files.** While the pages that belong to files are less than 10/27 = 37 % of the uncompressed memory (`vm_page_filecache_min_divisor = 27` in `vm_pageout.c`),
  it takes memory of programs and compresses it instead. So compressing begins far earlier than "when nothing is free", and at the warning 18.5 % of `U` still belongs to files.
  The first version of this document assumed a fixed 460 MiB. The rule only bites when that many files are in use; with builds, `node_modules` and a browser they are [A].
- Swapping has two more triggers: free pages below the kernel's reserve, which is what a sudden demand causes, and before sleep everything in the compressor that is older than 48 hours.
- The swapper runs throttled until `K` is 71.4 % of `U`. A fast demand can therefore pass 65.7 % and reach "critical" for a moment; a slow one stays at 2 while it swaps.
- The engine's memory counts as wired while the GPU uses it [A]. A large cache then makes `U` small and all three limits come early; this is why a big engine hurts twice.
  One thing speaks for it [C]: with a wired engine of 5,200 MiB this calculation lets swapping begin when macOS and other programs hold 2.4 GB, which fits the author's bound;
  unwired it would take 4.7 GB.
- **An engine that rests is not wired.** The article below shows that macOS compresses the weights of a language model in buffers shared with the GPU as soon as they are not held
  (19.7 GB there, on an M1 Max with MLX; fixed by raising the wired limit). Our expert cache is such a buffer and is not locked. While Jarvis waits for a build, macOS may
  compress or swap 2.8 GB of weights that compress badly and are on the SSD anyway. The calculation doesn't know this state. **To check first on the Mac.**
- macOS has no iOS-like jetsam for programs in use. At a warning it ends idle system services, one a second, and again after 10 minutes of lasting warning.
- When no swap space is left it ends the largest program if that one holds more than half of all compressed pages, otherwise it shows "out of application memory".
- Swap files are 1 GiB each, down to 256 MiB when there is no space. Swap moves in pieces of 64 KiB compressed, about 8 pages, for one page that is needed. So swapping in at random reads about 4 to 8 times too much [C].
- Compression ratio: "usually to about half" [[M]](https://mjtsai.com/blog/2016/07/22/what-exactly-is-compressed-memory), and "roughly two to one" on an M1 Max with a language model, an estimate of its author
  [[M]](https://dev.to/gugubibi/what-19-gb-of-memory-compression-taught-me-about-mlx-on-m1-max-3eha). The live value can be read, see below. Speed of the compressor on an M1: nothing found, 2 GB/s assumed [A].

### Cores and priorities

- Threads of the class background run only on the slow cores, also when the fast ones are idle. Utility and above use both [[M]](https://eclecticlight.co/2022/01/25/scheduling-of-threads-on-m1-series-chips-second-draft/). The same job took 7.4 s at the highest class and 114.7 s in the background on a Mac with 10 fast and 4 slow cores [[M]](https://eclecticlight.co/2025/09/10/command-tools-threads-and-qos/).
- `taskpolicy -c utility` limits a program to that class from its start. `taskpolicy -b` and `setpriority(PRIO_DARWIN_BG)` mean background [[M]](https://keith.github.io/xcode-man-pages/taskpolicy.8.html), and background also throttles the disk.
- On an M1: 5.3 fast cores' worth in all, against 4 × 0.17 = 0.7 in the background, so 7.8 times slower for a build that uses every core, and 1 / 0.17 = 5.9 times for one thread [C].
- The scheduler's deadline for a class that became ready is 0 ms for user-interactive, 37.5 user-initiated, 75 default, 150 utility, 250 background; a turn lasts 10 ms, for utility 4, for background 2 [[M]](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/sched_clutch.c). These are aims, not bounds.
- **A busy processor and the GPU.** Measured on an M4 with an 8B model [[M]](https://neurips.cc/virtual/2026/loc/sydney/170048), abstract only: saturated memory bandwidth slows writing by 72 %, light programs cost 1 to 4 points, and running the same video encode on the slow cores in the background costs the model 13.9 points **more**, because it lasts longer.

## What the tools need

| Tool | Peak memory | Time | |
|---|---|---|---|
| `next build` 16.5, 40 pages, 600 small components | 880 to 990 MB, up to 6 processes | 127 s the first time, 17 to 84 later | [L], later runs had its cache |
| `next build` 16.5, 268 pages | 7.6 GB, after tuning 5.8; its `tsc` alone 3.7 | 118, then 56 s on 2 cores | [M] [HackerNoon](https://hackernoon.com/how-we-cut-175-gb-from-our-nextjs-16-production-build) |
| `tsc` 5.9, same project | 770 to 830 MB | 26 to 84 s | [L] |
| `vite build` 8, same project | 190 MB | 3 s | [L] |
| `webpack` 5, same project | 470 MB | 69 s | [L] |
| `npm install`, 19,254 files, 495 MB | 640 to 730 MB | 13 to 70 s | [L], from the local store |
| `vite` dev server, idle | 90 to 170 MB | | [L] |
| `next dev`, idle after 12 pages | 430 MB | | [L] |
| `next dev` 16.3, nextjs.org, 50 routes | 840 MB (4,600 before that version) | | [M] [Next.js](https://nextjs.org/blog/next-16-3-turbopack) |
| `rustc`, one crate, debug | half of them under 193 MB, one in ten over 485; `cargo` itself 2,331, cranelift 879, ripgrep 331 | | [M] [perf.rust-lang.org](https://perf.rust-lang.org/), arm64 and x86 Linux, the larger of the two, 30 December; recalculated from the saved data |
| the same, release | half under 202 MB, one in ten over 769, `cargo` itself 3,936 | | [M] same data. **A release build of a large crate needs up to 1.7 times the debug figure** |
| `cargo build`, sum of n random crates of that list | n = 2: 490 (one in twenty: 1,180 to 1,280); 4: 1,020 (3,000); 8: 2,130 (4,390) | | [C] |
| Link step of a large program | 3 GB | | [A], from the task; no figure found for Apple's linker |
| Chrome, heavy pages | 1.97 GB with 1 page, 4.31 with 10; so 2.75 with 4 | | [M], [C] [CleanMyMac](https://cleanmymac.com/blog/firefox-vs-chrome-ram-usage), an M1 with 16 GB, 13 November 2026. On 8 GB a browser takes less |
| Safari, the same pages | 0.50 and 1.62 GB; so 0.87 with 4 | | [M], [C] same |
| Docker Desktop, idle | 1.5 to 4.8 GB in different reports | | [Mx] no consistent source |
| jest | one whole run 436 MB | | [Mx] nothing for each worker |

Times on the laptop vary because other people's work ran on it. An M1 core is about 1.9 times as fast (Geekbench 6: 2,369 against 1,230 [Mx]).

**How fast they grow** decides how early the guard must act: `npm install` 294 MB within 1 s and 493 within 2, `next build` 226 and 267, `tsc` 83 and 149 [L].
On an M1 about 1.9 times that: 560, 430 and 160 MB in a second [C].

**Not measured:** cargo and clang (no Rust or clang here), docker, jest, a real project of the owners.

## The engine

From the header of the model file (read directly by the first reader; the second checked the group sizes against the 7,236 MiB in `THEORY.md`), `expert_cache.h`, `expert_store.h`,
`qwen4exp_backend.mm`, `smol_server.mm` and `engine/docs/memory-and-speed.md` as of 11:30; others were changing them.

- 40 layers with 256 experts each. One expert is 0.66 to 1.15 MiB, 0.707 on average; in five groups by format. All: 7,236 MiB.
- A token uses 8 experts in each layer: 320, **226 MiB** [C].
- Everything except the cache takes 5,009 − 3,264 = 1,745 MiB, with `--kv-dir` about 1,835 [C].
- **The smallest cache is 267 MiB**, 64 slots in each of the five groups, and only when less than about 170 is asked for. Asking for 260, which is the guard's setting, gives **388**,
  because the largest group keeps its share [C]. (The first version said 255.) The guard should use the size the engine answers.
- **388 is the smallest that is worth using.** The largest group serves 27 layers, so one token needs 216 of its slots. With 64 of them nothing stays from one token to the next:
  9 to 12 % hits by the engine's own rule, about 200 MiB read for each token. With 248 slots it is 24 to 52 %, 110 to 170 MiB. The 120 MiB between the two buy 160 MiB of room and
  cost a fifth to three quarters more reading [C].
- **The fast mode ends at 60 % of the size the engine was started with**, or at 23 % of all experts, whichever is more (`qwen4exp_backend.mm`), counted in what is really filled:
  1,680 MiB for a start with 2,800, but **1,957 MiB for a start with 3,264**, which is what `core/src/models.blood` passes today (`engine.cache_mib`, default 3,264).
  A larger start therefore loses the fast mode earlier, and with macOS as assumed here 3,264 leaves only 0.4 GB until the warning. This document counts with 2,800.
- **Hits.** From the calibration table (which experts take 80, 90 and 95 % of the use in each layer), once with the best possible choice, once with the engine's own rule on random
  draws; recalculated by the second reader with the same result. The author measured 91 to 95 % at 3,264 MiB; the calculation gives 84 to 92. If half of a token's experts repeat in
  the next token, the engine's rule reaches 52 % at 388 MiB, 72 % at 1,054, 80 % at 1,684 and 89 % at 2,800; `engine/docs` uses that range.

Tokens a second in the exact mode, with the SSD free, half of it left and a quarter left for the older mode, and with the SSD free for the newer one:

| Cache, MiB | Hits, % | Read from the SSD for each token | Older exact mode | Half | Quarter | One command buffer |
|---:|---:|---:|---:|---:|---:|---:|
| 267 (asked 0) | 9 to 32 | 151 to 201 MiB | 3.6 | 2.4 | 1.5 | 5.8 |
| 388 (asked 260) | 24 to 42 | 130 to 170 | 3.9 | 2.7 | 1.7 | 6.5 |
| 593 | 33 to 51 | 111 to 151 | 4.1 | 2.9 | 1.9 | 7.1 |
| 1,054 | 46 to 63 | 83 to 121 | 4.5 | 3.3 | 2.2 | 8.3 |
| 1,545 | 58 to 73 | 62 to 94 | 4.8 | 3.7 | 2.6 | 9.7 |
| 1,683 | 61 to 75 | 24 to 37, for the next token | 27 fast | 26 | 24 | 27 fast |
| 2,796 | 79 to 88 | 12 to 20 | 27 | 26 | 24 | 27 |
| 3,262 | 84 to 92, measured 91 to 95 | 8 to 15 | 27 | 26 | 24 | 27 |

**The older exact mode** [C]: with exact routing the author measured 5.10 tok/s at full cache, 196 ms. Take off 23 to 37 for reading, 6 to 8 for the heavier weights of that run and 14 that newer
kernels save, and about 145 ms remain. They come from 81 separate orders to the GPU for each token, each with a CPU wake-up. Add 8 ms for starting 40 reads and the MiB at 1,430 MiB/s.
There the 81 orders cost more than the SSD.

**The exact mode of today** (`SMOL_EXACT_1CB`, on by default since 11:02) puts a token into one order and lets the GPU stop at each router. Calculated [C]: 37 ms as in the fast mode,
4 ms for 40 stops, 8 ms for starting the reads, then the reading. Now the SSD is the larger part (90 to 120 of 140 to 170 ms at 388 MiB), and a gigabyte of cache buys almost 3 tok/s.
Its own document says 5.6 to 8.8 tok/s at 260 MiB and 13 to 17 at 2,800. **It has never run**, and two things in the code speak against the 37 ms: this path switches off the fused and the paired
kernels of the fast mode (`!exact_1cb`), and each stop is a round trip between GPU and CPU. Until `smol-bench --mode sizes` has run on the Mac, all tables below use the older, slower figures.

**About the limit of 1,680 MiB for the fast mode.** The fast mode leaves out experts that aren't in memory. The author's own runs: with 97.5 to 98.3 % hits a perplexity of 5.1 to 5.9 (exact: 5.3), with 91 to 92 % 7.9 to 10.3.
The ledger has no run with fewer hits, except those with layers removed on purpose (15.6 and worse). Those hits are counted in the fast mode itself, where the router is pushed towards experts that are in memory
(`cache_prior` 0.40), so they read higher than the 61 to 75 % calculated here for 1,680 MiB without that push; the two can't be set against each other directly. That the answers get clearly worse there is
still the likely outcome, and the comment "where the fast mode was measured" has no entry behind it. Better: decide by the engine's own count of hits over the last 50 tokens, fast from 95 %, and measure it on the Mac.
If the true limit is near the full size, result 1 becomes sharper still.

**Reading a prompt** with a small cache: 512 tokens touch about 214 of 256 experts in each layer, 6 GB from the SSD, about 4 s more than usual. In pieces of 128 tokens it is 4.7 GB each [C].
In the fast mode a new size is applied between two pieces, so a large piece delays the giving back by up to 2.6 s at 197 tok/s [C]; in the exact mode it is applied between two layers. While tools run, pieces of 128 are better.
During a hold (somebody speaks) the engine applies a new size five times a second.

**All cores busy.** With equal priority each wake-up waits up to 1.1 ms (the shortest of 8 remaining turns of 10 ms; a thread that just woke usually comes first, so this is the bad end), so 3.9 becomes 2.6 tok/s with 81
wake-ups and 6.5 becomes 4.6 with 41 [C]. `smol_server.mm` now puts the thread that answers into the class user-interactive; builds belong in utility. In the fast mode it is 23 against 22.

**Reading doesn't wear out the SSD,** but it is a lot: 1.5 to 2.1 TB in an hour of writing without a pause [C], and at the smallest cache 0.6 to 1 GB every second, which builds on the same SSD feel.
The calculation slows the engine for the builds' use of the SSD but not the builds for the engine's.

## Where it tips over

`mac_sim.py --room`: how many MiB programs (browser, builds, servers) may take beside macOS [C].

| Loaded | Its size | Nothing compressed | Until warning | Until swap | Thrashing from |
|---|---:|---:|---:|---:|---:|
| Qwen, 3,264 as core starts it today | 5,099 | 0 | 380 | 560 | 2,480 |
| Qwen, 2,800 | 4,635 | 0 | 1,060 | 1,310 | 3,130 |
| Qwen, 1,683 | 3,518 | 220 | 2,530 | 2,990 | 4,520 |
| Qwen, 388 (asked 260) | 2,223 | 1,040 | 4,230 | 4,870 | 4,910 |
| Qwen, 267 (asked 0) | 2,102 | 1,110 | 4,390 | 5,050 | 4,980 |
| Dory, small or large file | 2,500 / 3,300 | 860 / 360 | 3,870 / 2,820 | 4,470 / 3,310 | 4,820 / 4,590 |
| nothing | 0 | 2,440 | 7,160 | 8,100 | 6,460 |

"Thrashing" means here that a build takes more than twice as long because pages it needs are compressed or on the SSD. With little loaded it comes before the warning and before swapping, so those
two columns are not the limit there. Without the kernel's rule for files (`--set mac.file_share=0`) the rows read 1,080 / 1,310 for the full cache, 4,900 / 5,380 for a cache of 255 and
8,030 / 8,720 for nothing, as the first version had them; the truth lies between, nearer to the table when many files are in use.

The table counts programs that use 85 % of their memory all the time, as compilers do. Browsers use less of theirs, so real mixtures come out like this
("1.6 x" is how much longer a build takes for want of memory):

| Combination | Needs | Full cache | Smallest in use | Engine parked |
|---|---:|---|---|---|
| 1 `next build`, 4 Safari pages, 2 dev servers | 2,870 | swaps 0.8 GB, 1.4 x | fits | fits |
| 3 `next build`, 4 Safari pages, 2 dev servers | 4,850 | **thrashes**, 2.1 x | warning, 1.7 x | 1.2 x |
| 1 `next build`, 4 heavy Chrome pages, 2 dev servers | 4,750 | swaps 1.7 GB, 1.6 x | warning, 1.4 x | fits |
| 3 `next build`, 4 heavy Chrome pages, 2 dev servers | 6,730 | **thrashes**, 2.6 x | swaps 0.9 GB, 1.8 x | 1.5 x |
| `cargo -j8` in a bad moment, Safari | 5,250 | **thrashes**, 3.0 x | swaps 0.2 GB, 2.0 x | 1.5 x |
| `cargo -j4` in a bad moment, Safari | 3,890 | **thrashes**, 2.2 x | 1.6 x | 1.1 x |
| `next build` with 268 pages, nothing else | 5,830 | **thrashes**, 3.4 x | **thrashes**, 2.1 x | 1.7 x |

So it starts at about 3 GB of tools and pages with the full cache, and at about 5 GB with the smallest. Three builds at once with a browser are 1.7 to 1.8 times slower even at the smallest
cache; one after the other they are not.

**What it looks like in the readings**

| | Calm | Squeezed | Swapping | Thrashing |
|---|---|---|---|---|
| `pressure_level` | 1 | 1 or 2 | 2 | 2, or 4 when the swapper falls behind |
| Compressor / unwired | under 40 % | 40 to 60 % | stays near 60 % | 60 % and more |
| `compressions`, `decompressions` | near 0 | many, few | many, some | both high, about equal |
| `swapouts` a second | 0 | 0 | in bursts | above 50 MiB/s, lasting |
| `swapins` a second | 0 | 0 | under a tenth of swapouts | a quarter of swapouts or more |
| `pageouts` | 0 | 0 | 0 | rises (changed files are written out) |
| "Available" | high | not a sign, see below | the same | the same |

`vm_stat 1` shows them, in pages of 16 KiB. The rates are [C]; the pattern follows from the kernel's rules and wasn't seen on our Mac. Two of its lessons went into the rules: pages that only
leave are macOS putting away what nobody uses, not an emergency; and a build can be twice as slow from compressing and unpacking alone, with level 2 and no swapping at all, so `decompressions`
has to be read as well.

**How much is written** if the cache never gives way [C]: three Node builds with Chrome 8 GiB in 7 minutes, `cargo -j8` 12 GiB in 10 minutes, a leak 8 GiB in 5 minutes. That is **70 to 100 GiB an hour**. With 154 TB
for five years there are 84 GB **a day**. An hour of thrashing now and then is harmless, thrashing every day isn't.

## Which lever helps, in this order

| | Lever | Gives | Costs |
|---|---|---|---|
| 1 | Make room **before** a tool that is known to be large | 2.4 GB of cache, 3.2 GB of room, within one token; the only thing that helped against a sudden 850 MB [L] | 27 to 4 tok/s for that time |
| 2 | Cache to its smallest at once, not in steps | the same. A middle size that keeps exactly 600 MB before the warning leaves the builds squeezed: in the case `bursts` they were slow for 118 of 300 s that way, for 1 s this way | with the newer exact mode a middle size would give the model up to half as much again |
| 3 | Fewer workers: `cargo -j4` instead of 8 | 1.4 GB in a bad moment | nothing in the calculation: 184 s both ways, and `-j8` is squeezed for 145 s instead of 66 and swaps 0.2 GiB |
| 4 | Builds in `utility` from their start, the engine's thread in user-interactive (done in the engine) | 2.6 to 3.9 tok/s when all cores are busy | nothing |
| 5 | A build that doesn't fit before swapping waits for the one before it, at most 120 s | no swapping | ready after 132 instead of 80 s (3 builds with Chrome) |
| 6 | **End** dev servers that nobody uses and start them again when needed | all of their memory, 0.2 to 0.8 GB each | 1 to 5 s at the next use [A] |
| | Pausing them (`SIGSTOP`) | only what macOS then compresses, half at best; and the processor | |
| 7 | Pause the newest build; it goes on when there is room or when no other build runs | stops its growth, doesn't free what it has | time |
| 8 | A rest after every token | SSD and GPU for others: 50 ms take off 16 % of 590 MiB/s. No memory | 16 % |
| 9 | Freezing helpers | no memory, a helper is a file. It only keeps new tools from starting | |
| 10 | Park the engine, as often as needed | 2.9 GB more until the warning | silence, about 5 s to come back [A] |

## The reading that counts

By the kernel's rule the pages of files are held at 37 % of the uncompressed memory. If that many files are in use, `available` (free + purgeable + files − 500, `core/src/system.blood`) reads
0.37 × uncompressed − 440 MB, whatever is compressed or swapped; with few files it reads about 0 as soon as macOS compresses. Neither says how far the warning is. What does, all from `host_statistics64`:

```
unwired  = free + active + inactive + compressor              free already holds the speculative pages
internal = internal_page_count - purgeable_count              memory of programs that is not compressed
ratio    = total_uncompressed_pages_in_compressor / (compressor + pages in the swap files)     kept between 1.5 and 3; 2 while the compressor holds under 100 MB
room     = 0.315 x unwired - 60 MB - internal + ratio x (0.5 x unwired - compressor)     until macOS warns
swap     = 0.252 x unwired - 60 MB - internal + ratio x (0.6 x unwired - compressor)     until macOS swaps
```

- 0.315 and 0.252 are the 50 and 40 % that are uncompressed at those two points, less the 37 % for files. With few files in use there is more room than this says.
- The kernel's counter of pages in the compressor also counts those that were swapped out, the compressor's own size doesn't (`vm_compressor.c`, `host.c`). The first version divided the two,
  which shows a better and better ratio the more is swapped. The pages in the swap files come from `vm.swapusage`.
- Each MiB less of wired cache gives 0.315 + 0.5 × ratio MiB of room, 1.3 at a ratio of 2 (the first version said 1.5 at any ratio). So:
  `cache = filled + (room - 600 - what is coming) / (0.315 + 0.5 x ratio)`.
- `filled` is what the engine really holds (its footprint less 1,835), not the size it was asked for, and what a growing cache has not filled yet belongs to "what is coming". Counted by its size,
  a cache that fills looks like free room a second time: in the calculation it then grew past its mark and was thrown away, every 12 s, with nothing running but a browser and two dev servers.
- If the engine's memory is not wired while it rests, a MiB less gives only 1 MiB. The formula still holds, the step is a quarter too small and the next look corrects it.

Calculated for a quiet Mac, with Safari, and with Safari and two dev servers: the old reading holds the cache at 2,300, 1,970 and 1,440 MiB, the new one at 2,800, 2,490 and 1,720. The last is
above the engine's limit and below the 5 % of margin, so the fast mode is gone there either way. This depends on the 2.9 GB assumed for macOS, so it's the second thing to check on the Mac.

## Thresholds for the guard

| What | Value | Where it comes from |
|---|---|---|
| Room to keep (`guard.target_mb`), read as `room` above | **600 MB** | In the test the memory fell by up to 87 MB below the wanted reserve with a look each second [L]. × 1.9 for the faster M1 × 3 builds = 496, and some air |
| Looks at the readings | every **250 ms** while a tool runs, else 1 s | then it fell by 41 MB at most [L], so 234 for three builds on the Mac |
| Largest cache (`engine.cache_mib`) | **2,800 MiB**, not 3,264 | 3,264 leaves 0.4 GB until the warning and puts the fast limit at 1,957 |
| Smallest cache | ask for **260**, which gives **388** | 267 (asking 0) gains 160 MB of room and loses the cache's use; over all 20 cases it changed 0.5 GiB of swapping |
| Step down | at once, to the smallest if the result is below 1.05 × the fast limit | lever 2 |
| Step up | after **10 s** of calm at level 1. The wait **doubles, up to 160 s**, each time a cache had to be given back within 60 s of growing, and one doubling is forgiven every 5 minutes | refilling 2.4 GB takes 1.6 s at 1.5 GB/s; without the doubling the case `bursts` grew and gave back 2.4 GB every 22 s, and `edge` seven times in 5 minutes |
| Start of a known tool | its last peak must be smaller than `swap`, minus what running tools will still take; or nothing else runs and the cache is at its smallest; or it has waited **120 s** | the edge where the SSD gets written; the 120 s because a watcher that never ends otherwise blocks it for ever [A] |
| Peak of a known tool | the largest of its last runs | `cargo` in a bad moment needs twice its usual [C] |
| Peak of an unknown tool | 1,000 MB for Node, 750 MB for each Rust job | `next build` and `tsc` [L]; 3,000 / 4 [C], from debug builds. Release builds need more (one crate in ten over 769 MB instead of 485); to measure |
| Rust jobs | room with the smallest cache / 750, at least 1, at most **4** | same; `guard.workers` = 2 is needlessly slow with free memory |
| Emergency (`guard.critical_mb`), with the smallest cache | level **4**; or more than **50 MiB/s** of swapouts for **2 s** while swapins are at least a **quarter** of them; or decompressions at the compressor's own pace for 2 s (2,000 MiB/s assumed, 128,000 pages) | 50 MiB/s of compressed pages mean 100 MB/s that don't fit, and use up the 84 GB of a day in 27 minutes. Swapouts alone parked the engine for good beside 10 Chrome pages; without the third a 5 GB tool thrashed for 148 s at level 2 |
| Leak | a tool nobody knows, or one that is past **1.5 times** its known peak; above **1,500 MB**; larger in each quarter of the last **20 s**, or 300 MB more than 20 s ago with growth in both halves and in the last quarter: pause it and ask | not end it: one `rustc` may reach 2.3 GB. "Larger at every look" missed a leak in jumps, "unknown" missed a known build that leaks, and one jump of a link step must not count |
| Free disk to start something large (`guard.disk_mb`) | **3,000 MB** | one swap file of 1 GiB, about 1 GB of build output, the stored conversation |
| Free disk that is an emergency | **1,100 MB** (the guard has 700) | below 1 GiB macOS can only make swap files of 512 and 256 MiB |
| After sleep | a gap of more than 10 s between two looks forgets all timers | the guard already does this |
| Written to swap in a day | tell the owner at **40 GB** | half of 84 |

## The cases

Means over the whole case; builds start after 30 s, the link step after 40, the build beside the call after 60. "Fixed": the cache never changes. "Rule 1": the cache follows `available`,
`next = cache + (available - 600)`, as the guard did this morning. "Proposed": this document. Tokens a second are those of the older exact mode; with the newer one the smallest figure is about 6
instead of 3.5 (`--one-buffer`). "Slow" counts the seconds in which builds lost more than a quarter to compressing, "thrashing" those in which they lost more than half [C].

| Case | | Tokens/s, mean and least | Fast, % of the time | Swapped, GiB | Slow, s | Thrashing, s | Builds ready after, s | Cache grew | |
|---|---|---|---:|---:|---:|---:|---:|---:|---|
| Nothing but the assistant | fixed | 27.0, 27.0 | 100 | 0.0 | 0 | 0 |  | 0 |  |
|  | rule 1 | 27.0, 27.0 | 100 | 0.0 | 0 | 0 |  | 0 |  |
|  | proposed | 27.0, 27.0 | 100 | 0.0 | 0 | 0 |  | 0 |  |
| 3 Node builds, 4 Chrome pages, 2 dev servers | fixed | 25.7, 21.1 | 100 | 8.1 | 412 | 49 | 96 | 0 |  |
|  | rule 1 | 3.8, 2.6 | 1 | 0.9 | 47 | 0 | 80 | 0 |  |
|  | proposed | 4.2, 3.7 | 1 | 0.0 | 81 | 0 | 132 | 0 |  |
| The same with Safari | fixed | 26.0, 21.2 | 100 | 3.9 | 54 | 30 | 84 | 0 |  |
|  | rule 1 | 4.3, 2.7 | 0 | 0.3 | 34 | 0 | 73 | 2 |  |
|  | proposed | 3.9, 3.4 | 0 | 0.3 | 32 | 0 | 73 | 0 |  |
| `cargo build`, all cores, Safari | fixed | 24.9, 21.5 | 100 | 12.0 | 210 | 68 | 240 | 0 |  |
|  | rule 1 | 5.4, 2.6 | 5 | 0.2 | 153 | 0 | 191 | 3 |  |
|  | proposed | 20.5, 3.6 | 73 | 0.0 | 66 | 0 | 184 | 1 |  |
| Link step, 3 GB within 2 s | fixed | 26.4, 23.6 | 100 | 3.9 | 32 | 30 | 72 | 0 |  |
|  | rule 1 | 8.3, 3.0 | 17 | 0.0 | 23 | 0 | 64 | 3 |  |
|  | proposed | 23.6, 3.5 | 86 | 0.0 | 22 | 0 | 64 | 1 |  |
| `npm install` | fixed | 26.5, 24.7 | 100 | 0.2 | 10 | 0 | 81 | 0 |  |
|  | rule 1 | 8.6, 3.9 | 18 | 0.0 | 0 | 0 | 74 | 1 |  |
|  | proposed | 26.7, 25.5 | 100 | 0.0 | 0 | 0 | 76 | 1 |  |
| Leak, 50 MB a second | fixed | 25.8, 25.7 | 100 | 8.2 | 267 | 45 |  | 0 |  |
|  | rule 1 | 5.9, 3.5 | 10 | 2.0 | 206 | 0 |  | 0 |  |
|  | proposed | 6.8, 3.8 | 13 | 0.0 | 0 | 0 |  | 0 | paused and asked after 50 s |
| Video call in Chrome and a build | fixed | 25.1, 23.4 | 100 | 0.8 | 292 | 0 | 99 | 0 |  |
|  | rule 1 | 4.5, 3.3 | 3 | 0.0 | 25 | 0 | 92 | 1 |  |
|  | proposed | 4.7, 3.6 | 4 | 0.0 | 0 | 0 | 89 | 0 |  |
| Lid closed for an hour during a build | fixed | 26.1, 23.2 | 100 | 0.6 | 66 | 0 | 100 | 0 |  |
|  | rule 1 | 7.8, 3.4 | 15 | 0.0 | 0 | 0 | 88 | 2 |  |
|  | proposed | 23.2, 3.6 | 85 | 0.0 | 0 | 0 | 88 | 2 |  |
| `cargo build`, 300 MB left on the disk | fixed | 26.8, 21.5 | 100 | 0.3 | 2 | 0 |  | 0 | macOS ends the build |
|  | rule 1 | 5.4, 2.6 | 5 | 0.2 | 153 | 0 | 191 | 3 |  |
|  | proposed | 20.5, 3.6 | 73 | 0.0 | 66 | 0 | 184 | 1 |  |
| **Added.** Unknown tool, 1.5 GB for 10 s, every 22 s | fixed | 25.7, 24.6 | 100 | 5.2 | 150 | 0 | 233 | 0 |  |
|  | rule 1 | 5.9, 3.7 | 7 | 0.0 | 55 | 0 | 230 | 11 |  |
|  | proposed | 9.3, 3.7 | 24 | 0.0 | 1 | 0 | 229 | 2 |  |
| Browser and servers swing around the limit of the fast mode | fixed | 26.8, 26.8 | 100 | 1.0 | 208 | 0 |  | 0 |  |
|  | rule 1 | 4.8, 4.6 | 1 | 0.1 | 0 | 0 |  | 0 |  |
|  | proposed | 8.7, 3.9 | 21 | 0.1 | 0 | 0 |  | 2 |  |
| 3 GB within half a second | fixed | 25.9, 23.6 | 100 | 4.1 | 33 | 33 | 74 | 0 |  |
|  | rule 1 | 11.9, 3.0 | 35 | 0.5 | 24 | 0 | 64 | 3 |  |
|  | proposed | 20.2, 3.5 | 71 | 0.6 | 24 | 0 | 64 | 1 |  |
| The 3 Node builds, never seen before | fixed | 25.7, 21.1 | 100 | 8.1 | 412 | 49 | 96 | 0 |  |
|  | rule 1 | 3.8, 2.6 | 1 | 0.9 | 47 | 0 | 80 | 0 |  |
|  | proposed | 4.1, 3.4 | 1 | 0.9 | 47 | 0 | 80 | 0 |  |
| `cargo -j8`, never seen, not reduced | fixed | 24.9, 21.5 | 100 | 12.0 | 210 | 68 | 240 | 0 |  |
|  | rule 1 | 5.4, 2.6 | 5 | 0.2 | 153 | 0 | 191 | 3 |  |
|  | proposed | 20.7, 3.3 | 74 | 0.2 | 145 | 0 | 184 | 1 |  |
| A build waits behind `tsc --watch`, which never ends | fixed | 23.8, 22.1 | 100 | 12.5 | 409 | 106 | 271 | 0 |  |
|  | rule 1 | 3.6, 2.7 | 1 | 0.5 | 180 | 0 | 220 | 2 |  |
|  | proposed | 4.3, 3.4 | 2 | 0.5 | 81 | 0 | 336 | 0 | started anyway after 120 s of waiting |
| A known build that leaks this time | fixed | 25.8, 25.7 | 100 | 24.7 | 273 | 164 |  | 0 |  |
|  | rule 1 | 5.9, 3.5 | 10 | 2.0 | 236 | 94 |  | 0 |  |
|  | proposed | 5.4, 3.8 | 7 | 0.0 | 0 | 0 |  | 0 | paused and asked after 49 s |
| Leak in jumps of 300 MB | fixed | 25.8, 25.7 | 100 | 13.7 | 273 | 162 |  | 0 |  |
|  | rule 1 | 5.4, 3.2 | 8 | 1.9 | 241 | 0 |  | 0 |  |
|  | proposed | 6.2, 3.8 | 10 | 0.0 | 0 | 0 |  | 0 | paused and asked after 40 s |
| 5 GB for 40 s, twice | fixed | 25.4, 24.6 | 100 | 46.3 | 254 | 247 | 328 | 0 |  |
|  | rule 1 | 5.8, 3.2 | 8 | 1.0 | 160 | 149 | 281 | 6 |  |
|  | proposed | 16.8, 0.0 | 61 | 1.0 | 132 | 4 | 268 | 2 | engine parked 39 to 98 s and 209 to 268 s |
| 10 heavy Chrome pages, a build | fixed | 26.0, 24.3 | 100 | 3.3 | 294 | 0 | 104 | 0 |  |
|  | rule 1 | 3.8, 3.2 | 1 | 0.7 | 281 | 0 | 98 | 0 |  |
|  | proposed | 4.2, 3.6 | 2 | 0.7 | 282 | 0 | 98 | 0 |  |

- **Three builds, Chrome and the model at once** is the one wish of the requirements that doesn't fit. One after the other they need 132 s and no swap; all at once 80 s and 0.9 GiB of swap,
  which costs nothing noticeable if it stays at that. The owners can also take Safari or fewer heavy pages. When nobody has seen the builds before, there is no choice: 0.9 GiB.
- **The fast mode does not come back beside Safari and two dev servers**, nor beside a video call: about 1.8 GB of pages and servers is the most that leaves room for the 1,764 MiB of experts that the rule wants for it [C]. Ending the larger
  dev server (840 MB) while nobody uses it brings it back.
- **A fixed cache looks best in tokens** because the engine's memory is the last that macOS touches. The builds and the rest of the Mac pay for it.
- **npm install** isn't a problem of memory but of 19,000 small files. Spotlight and backups then read them again. A `.metadata_never_index` file in the workspace's `node_modules` may help [A].
- **Video call:** its needs (2 GB, 1.5 cores) are assumed. The GPU is shared as well, which the calculation doesn't know. Use the engine's rest after each token there.
- **Sleep:** the memory stays as it is. A portable Mac also writes it to the SSD for a long sleep [Mx], up to 8 GB each time.
- **Full disk:** without swap macOS ends programs. The small cache is what keeps it away, so the guard should go there early when less than 3 GB are free.
- **The added cases** each broke the first version and hold now (`--check`). Three limits remain. `sudden`: 3 GB within half a second still swap 0.6 GiB and reach level 4 for a moment. `chrome10`: ten heavy
  Chrome pages keep builds squeezed for the whole time at level 2, and the rules do nothing about a lasting warning; after 10 minutes of it macOS ends idle services of its own. `watcher`: the build that
  starts after 120 s swaps 0.5 GiB; asking the owner instead would be the other choice.
- The calculation ends any dev server in an emergency unless the case marks it as in use. The guard has to know which ones the owner is looking at.

## Tried in small on Linux

A program with the engine's calibration table, its replacement rule, reads past the system's file cache and a guard; beside it a real `next build`; both in one memory group of 1.5 GB without swap. Sizes 1 : 4.4.

| | Build | Least memory free | Stand-in for the engine |
|---|---|---:|---|
| Fixed cache of 700 MB | memory ran out after 10 s, everything was ended | 0 | ended |
| Guard, reserve 200, each second | ready | 113 and 139 MB | 3.8 to 5.3 tok/s, went to 127 MB and came back to 700 |
| Reserve 200, every 250 ms | ready | 159 | 5.0 |
| Reserve 100, each second | ready, 3 times | 27, 40, 47 | 3.9 to 5.4 |
| Reserve 100, every 250 ms | ready, 2 times | 60, 62 | 5.3 to 5.4 |
| 850 MB within 0.4 to 1 s, reserve 200 | 2 of 3 survived | 0 | ended 3 of 3 times |
| The same, room made before | ready | 329 | 5.1 |

- `next build` alone with less memory: ready with 1,500 MB, ended by the kernel with 1,000 and below. Without swap there is no slow zone, only an edge.
- Reading beside a build was not slower than alone (40 and 43 to 48 ms for each token's 40 MB): this small build hardly uses the disk.

**What can be carried over:** how far a reading each second or each quarter second lags behind real builds; that room must be made before a sudden demand; the arithmetic of shrinking and growing.
**What can't:** everything about swap and the compressor (there was none here), macOS's choice of pages, the GPU, wired memory, the classes of priority, speeds of this SSD and processor. Linux ends programs where macOS gets slow.
The second reader did not repeat these runs.

## How sure is this

All 20 cases with the proposed rules, one assumption changed at a time (`--set`):

| Changed | Cases that thrash for more than 5 s | Worst | Swapped in all 20, GiB | Fast, mean share of the time |
|---|---:|---:|---:|---:|
| nothing | 0 | 4 s | 4.3 | 40 % |
| compression ratio 1.5 instead of 2 | 0 | 4 s | 18.0 | 36 % |
| ratio 3 | 0 | 0 s | 0.2 | 76 % |
| 1.8 GB wired by macOS instead of 1.3 | 0 | 4 s | 11.4 | 37 % |
| 1.5 GB of rarely used memory instead of 0.9 | 0 | 4 s | 9.1 | 37 % |
| no rule for files (the first version's model) | 0 | 4 s | 3.5 | 55 % |
| the engine started with 3,264 | 0 | 4 s | 7.9 | 38 % |
| **compressor at 1 GB/s instead of 2** | **10** | 180 s | 4.4 | 39 % |
| the same, emergency at 1,000 MiB/s of decompressions | 3 | 175 s | 2.5 | 45 % |
| **memory touched every second instead of every two** | 3 | 175 s | 2.5 | 45 % |

- The first version said that no case thrashes under other assumptions. It had not tried the two it called its weakest. With either of them half as good, the levers no longer keep builds from
  taking twice as long: `cargo` for 54 s, `link` for 29 s, the 5 GB tool for 3 minutes. The limit for decompressions has to be set from the compressor's measured speed.
- The weakest numbers, in this order: the speed of the compressor and how often a program touches its memory (every 2 s); whether the engine's memory is wired, also while it rests; what macOS takes; how many
  files are in use; the speed of either exact mode.
- With the first version's own files, `--check` failed at a ratio of 1.5 in 6 of its 10 cases (the fast mode did not come back even beside Safari alone), because it divided by 1.5 at any ratio.

**First on the Mac, in this order** (an hour):

1. `vm_stat`, `sysctl vm.swapusage kern.memorystatus_vm_pressure_level` after a restart, with the engine loaded and writing, and again after it has rested for a minute beside a build: is its memory
   wired, and does macOS compress or swap it while it rests?
2. `vm_stat 1` during a `next build`: do the pages of files stay near 37 % of the uncompressed memory, and what does `available` read?
3. `smol-bench MODEL.gguf --mode sizes`: tokens a second and quality with 0, 260, 1000, 1700, 2300, 2800 in both exact modes, and the hits at which the fast mode still answers well.
4. The same beside `yes > /dev/null` eight times.
5. `/usr/bin/time -l` for a real `next build` and `cargo build -j4`, debug and release.
6. Compress and unpack 2 GB of a Node heap (`memory_pressure`, or a program that touches more than fits) and read `compressions` and `decompressions`: the compressor's speed.

Then put the numbers into `bench/cases.json`.

## What the second reading changed

Recalculated from the engine's code and the kernel's source, sources opened again, the calculation run with ten harder cases.

**Wrong, and corrected here and in `bench/`**

1. The smallest cache is 267 MiB, not 255; the hits listed for "255" belonged to 388. At 267 the cache hardly works (9 to 12 % hits).
2. The exact mode with 81 orders for each token is no longer the engine's default. "The orders cost more than the SSD" holds only for the older mode.
3. macOS holds back 37 % of the uncompressed memory for files, not 460 MiB. Room with a small cache or a parked engine was 0.5 to 0.9 GB too large.
4. The live compression ratio as it was written grows with every page that is swapped out.
5. One MiB of cache is 0.315 + 0.5 × ratio MiB of room, not 1.5 at any ratio. With the old figure the fast mode never came back at a ratio of 1.5.
6. The rule for the cache counted a filling cache twice and then flapped every 12 s without any tool running. The calculation hid it by reading memory and cache size at different moments.
7. Ten seconds of calm are not enough against a tool that comes back every 22 s: now the wait doubles.
8. A waiting build starved behind a tool that never ends; a paused build was not woken while the warning lasted; the engine could be parked only once.
9. The leak rule missed a known tool that leaks and a leak that grows in jumps.
10. Swapouts alone are not an emergency, and thrashing in the compressor without swapping was not one. Both are now.
11. "Available stays near 0" is true only with few files in use; with many it reads a few hundred MB while macOS swaps. The old reading loses the fast mode beside Safari and two dev servers,
    not beside Safari alone.
12. Background is 6 to 8 times slower, 8 only for a build on every core.
13. Smaller things: the 600-times rule is a reply under an article, not a measurement; AnandTech's and Apple's pages are gone; `cargo` itself needs 2,331 MB and ripgrep 331 on the larger of the two
    platforms; perplexity with layers removed starts at 15.6; hits in the ledger are counted with the router pushed towards the cache.

**Checked and found right:** the kernel's three limits and the level numbers 1, 2 and 4 of the sysctl; swap file sizes and the 64 KiB pieces; what macOS ends and when; the scheduler's table; `taskpolicy`;
the group sizes of the model (they add up to 7,236 MiB); 388 for a request of 260; the limit of 1,680 MiB; the hits from 388 MiB up; the ledger's perplexities; `set_calm` is the background class; the figures of
Notebookcheck, Eclectic Light, HackerNoon, Next.js, CleanMyMac, the Elastic forum, the two articles on compression, the NeurIPS abstract; the statistics of `rustc`; every sum in the thresholds.

**Not checked by either reader:** anything on a Mac. Beyond that the second reader did not open the model file's header, MacRumors (refused), AnandTech and Apple's forum (gone), Geekbench, the figures for
Docker and jest; did not repeat the runs on Linux; and did not look for a second source for the compressor's speed, random reads of 16 KB or what macOS takes on 8 GB.

**For other files** (not changed by the second reader): `engine.cache_mib` defaults to 3,264 in `core/src/settings.blood`; the guard keeps 1,750 MiB for the engine without its cache where `--kv-dir` makes it
1,835; `set_calm` in `core/src/system.blood` is the background class; `docs/DESIGN.md` says "back to full after 10 s of calm" and "available memory says nothing".
