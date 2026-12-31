# Load: what this Mac can carry

How the assistant behaves on a 13-inch MacBook Pro M1 (8 GB, 4 fast and 4 slow cores, 8-core GPU) when builds, browsers and Qwen 4 want
the memory at the same time. Written on 31 December 2026. **Nothing here was measured on our own Mac.**

Every figure carries a letter:

- **[M]** measured by somebody on a Mac, or read from the source code of macOS, with a link. **[Mx]** is the same, but I only saw it in the excerpt of a search, not on the page.
- **[L]** measured by me today on a Linux laptop (i5-10310U, NVMe), in memory groups of at most 1.5 GB.
- **[C]** calculated from such figures, the calculation is given. **[A]** assumed, because I found nothing.

The calculation is a program: `python3 bench/mac_sim.py` (`--room`, `--speed`, `--check`, `--case link --policy proposed --trace`,
`--set mac.ratio=1.5`). Its numbers are in `bench/cases.json`.

## The results first

1. **The engine has two speeds, not a slope.** About 27 tokens a second with 1.7 GB of experts or more, about 4 to 5 below that. Between 0.3 and 1.6 GB
   a whole gigabyte buys less than one token a second [C]. So the cache should be either large or at its smallest.
2. **With the full cache there is room for about 1.1 GB** of programs beside macOS until macOS warns, 1.3 GB until it swaps. With the smallest cache it is 4.9
   and 5.4 GB, with a parked engine 8.0 and 8.7 GB [C].
3. **"Available memory" is the wrong reading on a Mac.** macOS compresses instead of letting it fall. A guard that wants 600 MB available gives up the fast
   mode as soon as Safari is open. The room until the kernel's own warning is a better reading, and it can be calculated from the same call.
4. **A fixed cache loses.** In the test here the group ran out of memory 10 s after a real `next build` started. With a cache that gives way the same build
   finished every time [L].
5. **A sudden 850 MB beats every guard that only reacts**, also one that looks four times a second. It went well only when the room was made before the start [L].
6. **Builds must not go into the background class.** That makes them about 8 times slower on an M1 [C], so they hold their memory 8 times longer, and measurements on an M4 say the same work then
   disturbs a language model more, not less [M].
7. **Changing to Dory frees no memory.** It needs 2.5 to 3.3 GB, Qwen with its smallest cache 2.1 GB [C].

## The machine

| What | Figure | |
|---|---|---|
| Memory bandwidth | 68.25 GB/s in theory, one fast core reads 58 GB/s | [Mx] [AnandTech](https://www.anandtech.com/show/16252) |
| | GPU reads 51.0 GB/s, 4 fast cores 60.1, both together 63.4 | [M] `engine/hillclimb/THEORY.md`, an 8 GB M1 |
| SSD in a row, 256 GB | reads 2,900 MB/s, writes 2,215; second source 2,798 and 2,194 | [M] [Notebookcheck](https://www.notebookcheck.net/M2-MacBook-Pro-13-with-256-GB-storage-has-a-33-50-slower-SSD-than-its-M1-equivalent.631793.0.html) |
| SSD in a row, 512 GB | reads 2,850 to 2,950 MB/s, writes about 3,400 (M1 Air, screenshots of users) | [Mx] [MacRumors](https://forums.macrumors.com/threads/recent-m1-macbook-air-with-slower-ssd.2349295) |
| | M1 mini "500 GB": 3.1 and 2.9 GB/s with 10 GB files | [M] [Eclectic Light](https://eclecticlight.co/2020/12/12/how-fast-is-the-ssd-inside-an-m1-mac/) |
| Random, 650 KB blocks | 1.60 GB/s with 8 to 12 threads; one piece of 660 KB 1.75, three pieces of 220 KB 1.35 | [M] `THEORY.md`; the size of that SSD isn't stated |
| Random, 4 KB, one at a time | reads 63 MB/s, writes 39 on "an M1" | [Mx] a post on MacRumors; the excerpt didn't say in which thread or for which size |
| Random, 16 KB, one at a time | about 230 MB/s: 65 µs of waiting (from the line above) and 5.6 µs of transfer | [C]; I found no measurement |
| Endurance | Apple states nothing. "At least 600 times the capacity" is a rule of thumb: 154 TB for 256 GB, 307 TB for 512 GB | [M] for the rule: [Eclectic Light](https://eclecticlight.co/2022/12/02/tracking-swap-space-is-it-wearing-out-your-ssd/) |
| | one M1 with 256 GB showed 1 % used after 12.3 TB written | [Mx] [Apple's forum](https://discussions.apple.com/thread/252532855) |
| Slow core against fast core | 0.27 to 0.35 at full clock; 0.12 to 0.24 in the background class, at 0.8 to 1.6 GHz | [Mx], [M] [Eclectic Light](https://eclecticlight.co/2021/12/07/comparing-performance-of-m1-chips-4-icestorm/) |

**What macOS itself takes.** I found no clean measurement for 8 GB. The best bound comes from the engine: its author ran it with 5,009 to 5,438 MiB
"swap-free" on an 8 GB M1, so everything else fitted into 2.8 to 3.2 GB [C]. The calculation uses 1,300 MiB fixed ("wired"), 700 in use, 900 rarely used [A], and 460 MiB of
files and free pages that macOS wants to keep [A]. An idle 24 GB Mac has 2,564 MiB wired [[M]](https://discuss.elastic.co/t/metricbeat-system-memory-on-macos-arm64-free-and-inactive-memory-under-reported-4x-page-size-hard-coded-to-4-kib/391670.md).

### How macOS handles a shortage

From the kernel's source, main branch, read today:
[memorystatus_notify.md](https://github.com/apple-oss-distributions/xnu/blob/main/doc/vm/memorystatus_notify.md),
[memorystatus_kills.md](https://github.com/apple-oss-distributions/xnu/blob/main/doc/vm/memorystatus_kills.md),
[vm_compressor.c](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/vm/vm_compressor.c). All [M].

Let `U` be all memory that isn't wired (active + inactive + free + speculative + compressor), and `K` what the compressor occupies.

| It happens | when `K` is more than | and ends below |
|---|---|---|
| Warning (`kern.memorystatus_vm_pressure_level` = 2) | 50 % of `U` | 40 % |
| Swapping to the SSD begins | 60 % of `U` | |
| Critical (4) | 65.7 % of `U` | 60 % |

- The engine's memory counts as wired while the GPU uses it [A], so a large cache makes `U` small and all three limits come early. This is why a big engine hurts twice.
- macOS has no iOS-like jetsam for programs in use. At a warning it ends idle system services, one a second, and again after 10 minutes of lasting warning.
- When no swap space is left it ends the largest program if that one holds more than half of all compressed pages, otherwise it shows "out of application memory".
- Swap files are 1 GiB each, down to 256 MiB when there is no space. Swap moves in pieces of 64 KiB compressed, about 8 pages, for one page that is needed. So swapping in at random reads about 4 to 8 times too much [C].
- Compression ratio: "usually to about half" [[M]](https://mjtsai.com/blog/2016/07/22/what-exactly-is-compressed-memory), and 2:1 on an M1 Max with a language model [[M]](https://dev.to/gugubibi/what-19-gb-of-memory-compression-taught-me-about-mlx-on-m1-max-3eha). The live value can be read, see below. Speed of the compressor on an M1: nothing found, 2 GB/s assumed [A].
- The same article shows that macOS compresses the memory of a language model that isn't fixed in place (19.7 GB there). Our expert cache isn't fixed. **To check first on the Mac.**

### Cores and priorities

- Threads of the class background run only on the slow cores, also when the fast ones are idle. Utility and above use both [[M]](https://eclecticlight.co/2022/01/25/scheduling-of-threads-on-m1-series-chips-second-draft/). The same job took 7.4 s at the highest class and 114.7 s in the background on a newer Mac [[M]](https://eclecticlight.co/2025/09/10/command-tools-threads-and-qos/).
- `taskpolicy -c utility` limits a program to that class from its start. `taskpolicy -b` and `setpriority(PRIO_DARWIN_BG)` mean background [[M]](https://keith.github.io/xcode-man-pages/taskpolicy.8.html).
- On an M1: 5.3 fast cores' worth in all, against 4 × 0.17 = 0.7 in the background, so 7.8 times slower [C].
- A thread that becomes ready waits at most 0 ms in the class user-interactive, 37.5 user-initiated, 75 default, 150 utility, 250 background; a turn lasts 10 ms, for utility 4 [[M]](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/sched_clutch.c).
- **A busy processor and the GPU.** Measured on an M4 with an 8B model [[M]](https://neurips.cc/virtual/2026/loc/sydney/170048), abstract only: saturated memory bandwidth slows writing by 72 %, light programs by 1 to 4 points, and moving the same work to the slow cores costs the model 13.9 points **more**, because it lasts longer.

## What the tools need

| Tool | Peak memory | Time | |
|---|---|---|---|
| `next build` 16.5, 40 pages, 600 small components | 880 to 990 MB, up to 6 processes | 127 s the first time, 17 to 84 later | [L], later runs had its cache |
| `next build`, 268 pages | 7.6 GB, after tuning 5.8; its `tsc` alone 3.7 | 118, then 56 s on 2 cores | [M] [HackerNoon](https://hackernoon.com/how-we-cut-175-gb-from-our-nextjs-16-production-build) |
| `tsc` 5.9, same project | 770 to 830 MB | 26 to 84 s | [L] |
| `vite build` 8, same project | 190 MB | 3 s | [L] |
| `webpack` 5, same project | 470 MB | 69 s | [L] |
| `npm install`, 19,254 files, 495 MB | 640 to 730 MB | 13 to 70 s | [L], from the local store |
| `vite` dev server, idle | 90 to 170 MB | | [L] |
| `next dev`, idle after 12 pages | 430 MB | | [L] |
| `next dev` 16.3, nextjs.org, 50 routes | 840 MB (4,600 before that version) | | [M] [Next.js](https://nextjs.org/blog/next-16-3-turbopack) |
| `rustc`, one crate, debug | half of them under 193 MB, one in ten over 480; `cargo` itself 2,315, cranelift 879, ripgrep 306 | | [M] [perf.rust-lang.org](https://perf.rust-lang.org/), arm64 and x86 Linux, 30 December |
| `cargo build`, sum of n random crates of that list | n = 2: 490 (one in twenty: 1,180); 4: 1,020 (3,020); 8: 2,130 (4,380) | | [C] |
| Link step of a large program | 3 GB | | [A], from the task; I found no figure for Apple's linker |
| Chrome, heavy pages | 1.97 GB with 1 page, 4.31 with 10; so 2.75 with 4 | | [M], [C] [CleanMyMac](https://cleanmymac.com/blog/firefox-vs-chrome-ram-usage), M1, November 2026 |
| Safari, the same pages | 0.50 and 1.62 GB; so 0.87 with 4 | | [M], [C] same |
| Docker Desktop, idle | 1.5 to 4.8 GB in different reports | | [Mx] no consistent source |
| jest | one whole run 436 MB | | [Mx] nothing for each worker |

Times on the laptop vary because other people's work ran on it. An M1 core is about 1.9 times as fast (Geekbench 6: 2,369 against 1,230 [Mx]).

**How fast they grow** decides how early the guard must act: `npm install` 294 MB within 1 s and 493 within 2, `next build` 226 and 267, `tsc` 83 and 149 [L].
On an M1 about 1.9 times that: 560, 430 and 160 MB in a second [C].

**Not measured:** cargo and clang (no Rust or clang here), docker, jest, a real project of the owners.

## The engine

From the header of the model file (read directly), `expert_cache.h`, `expert_store.h` and `qwen4exp_backend.mm` as of 11:00 today; others were changing them.

- 40 layers with 256 experts each. One expert is 0.66 to 1.15 MiB, 0.707 on average; in five groups by format. All: 7,236 MiB.
- A token uses 8 experts in each layer: 320, **226 MiB** [C].
- Everything except the cache takes 5,009 − 3,264 = 1,745 MiB, with `--kv-dir` about 1,835 [C].
- **The smallest cache is 255 MiB** (64 slots for each group), but only when 0 is asked for. Asking for 260 gives 388, because the largest group keeps its share [C]. The guard should
  use the size the engine answers. An hour earlier the limit was 288 slots, that was 961 MiB.
- **Hits.** From the calibration table (which experts take 80, 90 and 95 % of the use in each layer), once with the best possible choice, once with the engine's own rule on random
  draws. The author measured 91 to 95 % at 3,264 MiB; the calculation gives 84 to 92.

| Cache, MiB | Hits, % | Read from the SSD for each token | SSD free | Half of it left | A quarter left |
|---:|---:|---:|---:|---:|---:|
| 255 (388 real) | 23 to 42 | 131 to 171 MiB | 3.9 tok/s | 2.7 | 1.7 |
| 593 | 33 to 51 | 111 to 151 | 4.1 | 2.9 | 1.9 |
| 1,054 | 46 to 63 | 83 to 121 | 4.5 | 3.3 | 2.2 |
| 1,545 | 58 to 73 | 62 to 94 | 4.8 | 3.7 | 2.6 |
| 1,683 | 61 to 75 | 24 to 37, for the next token | 27 | 26 | 24 |
| 2,796 | 79 to 88 | 12 to 20 | 27 | 26 | 24 |
| 3,264 | 84 to 92, measured 91 to 95 | 8 to 15 | 27 | 26 | 24 |

How the lower part comes about [C]: with exact routing the author measured 5.10 tok/s at full cache, 196 ms. Take off 23 to 37 for reading, 6 to 8 for the heavier weights of that run and 14 that newer
kernels save, and about 145 ms remain. They come from 81
separate orders to the GPU for each token, each with a CPU wake-up. Add 8 ms for starting 40 reads and the MiB at 1,430 MiB/s. So below the limit **the 81 orders cost more than the SSD**, and fewer
orders for each token would help more than any cache size.

**About the limit of 1,680 MiB for the fast mode.** The fast mode leaves out experts that aren't in memory. The author's own runs: with 97.5 to 98.3 % hits a perplexity of 5.1 to 5.9 (exact: 5.3), with 91 to 92 % 7.9 to 10.3.
The ledger has no run with fewer hits, except those with layers removed on purpose. At 1,680 MiB I calculate 61 to 75 %. I expect clearly worse answers there, and the comment "where the fast mode was measured" has
no entry behind it. Better: decide by the hits of the last 50 tokens, fast from 95 %, and measure it on the Mac. If the true limit is near the full size, result 1 becomes sharper still.

**Reading a prompt** with the smallest cache: 512 tokens touch about 214 of 256 experts in each layer, 6 GB from the SSD, about 4 s more than usual. In pieces of 128 tokens it is 4.7 GB each [C].
A new size is applied between two pieces, so a large piece delays the giving back by up to 2.6 s at 197 tok/s [C]. While tools run, pieces of 128 are better for that.

**All cores busy.** With equal priority each of the 81 wake-ups waits about 1.1 ms (the shortest of 8 remaining turns of 10 ms), so 3.4 becomes 2.6 tok/s [C]. The thread that drives the GPU should be in
the class user-interactive, builds in utility. In the fast mode it is 23 against 22.

**Reading doesn't wear out the SSD,** but it is a lot: 1.5 to 2.5 TB in an hour of writing without a pause [C].

## Where it tips over

`mac_sim.py --room`: how many MiB programs (browser, builds, servers) may take beside macOS [C].

| Loaded | Its size | Nothing compressed | Until warning | Until swap | Thrashing from |
|---|---:|---:|---:|---:|---:|
| Qwen, 2,800 | 4,635 | 0 | 1,080 | 1,310 | 3,130 |
| Qwen, 1,683 | 3,518 | 1,070 | 2,760 | 3,090 | 4,640 |
| Qwen, 255 | 2,090 | 2,500 | 4,900 | 5,380 | 5,350 |
| Dory, small or large file | 2,500 / 3,300 | 2,090 / 1,290 | 4,280 / 3,080 | 4,720 / 3,440 | 5,120 / 4,740 |
| nothing | 0 | 4,590 | 8,030 | 8,720 | 7,610 |

"Thrashing" means here that a build takes more than twice as long because pages it needs are compressed or on the SSD.

The table counts programs that use 85 % of their memory all the time, as compilers do. Browsers use less of theirs, so real mixtures come out like this
("1.6 x" is how much longer a build takes for want of memory):

| Combination | Needs | Full cache | Smallest cache |
|---|---:|---|---|
| 1 `next build`, 4 Safari pages, 2 dev servers | 2,870 | swaps, 1.4 x | fits |
| 3 `next build`, 4 Safari pages, 2 dev servers | 4,850 | **thrashes**, 2.1 x | fits just below the warning, 1.5 x |
| 1 `next build`, 4 heavy Chrome pages, 2 dev servers | 4,750 | swaps, 1.6 x | fits, 1.2 x |
| 3 `next build`, 4 heavy Chrome pages, 2 dev servers | 6,730 | **thrashes**, 2.6 x | swaps, writes about 0.7 GB, 1.7 x; fits with a parked engine |
| `cargo -j8` in a bad moment, Safari | 5,250 | **thrashes**, 3.0 x | warning, just no swapping, 1.9 x |
| `cargo -j4` in a bad moment, Safari | 3,890 | **thrashes**, 2.2 x | fits, 1.2 x |
| `next build` with 268 pages, nothing else | 5,830 | **thrashes**, 3.4 x | swaps, 2.0 x; park the engine |

So it starts at about 3 GB of tools and pages with the full cache, and at about 5.5 GB with the smallest.

**What it looks like in the readings**

| | Calm | Squeezed, harmless | Swapping | Thrashing |
|---|---|---|---|---|
| `pressure_level` | 1 | 1 or 2 | 2 | 4 |
| Compressor / unwired | under 40 % | 40 to 60 % | stays at 60 % | above 60 % |
| `compressions`, `decompressions` | near 0 | many, few | many, some | both high, about equal |
| `swapouts` a second | 0 | 0 | in bursts | above 50 MiB/s, lasting |
| `swapins` a second | 0 | 0 | under a tenth of swapouts | as many as swapouts |
| `pageouts` | 0 | 0 | 0 | rises (changed files are written out) |
| "Available" | high | small and **unchanged** | small and unchanged | the same |

`vm_stat 1` shows them, in pages of 16 KiB. The rates are [C]; the pattern follows from the kernel's rules and wasn't seen on our Mac.

**How much is written** if the cache never gives way [C]: three Node builds with Chrome 8 GiB in 7 minutes, `cargo -j8` 12 GiB in 10 minutes, a leak 8 GiB in 5 minutes. That is **70 to 100 GiB an hour**. With 154 TB
for five years there are 84 GB **a day**. An hour of thrashing now and then is harmless, thrashing every day isn't.

## Which lever helps, in this order

| | Lever | Gives | Costs |
|---|---|---|---|
| 1 | Make room **before** a tool that is known to be large | 2.5 GB within one token; the only thing that helped against a sudden 850 MB [L] | 27 to 4 tok/s for that time |
| 2 | Cache to its smallest at once, not in steps | the same | a middle size costs the fast mode as well and gives little |
| 3 | Fewer workers: `cargo -j4` instead of 8 | 1.4 GB in a bad moment | about 8 % more time: the 4 slow cores add little, and `-j8` gets slowed by compressing |
| 4 | Builds in `utility` from their start, the engine's GPU thread in user-interactive | 2.6 to 3.4 tok/s when all cores are busy | nothing |
| 5 | A build that doesn't fit before swapping waits for the one before it | no swapping | ready after 114 instead of 76 s (3 builds with Chrome) |
| 6 | **End** idle dev servers and start them again when needed | all of their memory, 0.2 to 0.8 GB each | 1 to 5 s at the next use [A] |
| | Pausing them (`SIGSTOP`) | only what macOS then compresses, half at best; and the processor | |
| 7 | Pause the newest build | stops its growth, doesn't free what it has | time |
| 8 | A rest after every token | SSD and GPU for others: 50 ms take off 16 % of 590 MiB/s. No memory | 16 % |
| 9 | Freezing helpers | no memory, a helper is a file. It only keeps new tools from starting | |
| 10 | Park the engine | 3.1 GB more until the warning | silence, about 5 s to come back [A] |

## The reading that counts

`available` stays at the few hundred MB that macOS keeps, whether the Mac is calm or drowning. What says how much room is left:

```
unwired = free + active + inactive + compressor              (host_statistics64; free already holds the speculative pages)
ratio   = total_uncompressed_pages_in_compressor / compressor_page_count      between 1.5 and 3, 2 when the compressor is almost empty
spare   = max(0, free + purgeable + external - 460 MB)
room    = spare + (ratio - 1) x (0.5 x unwired - compressor)          until macOS warns
swap    = room + (ratio - 1) x 0.1 x unwired                          until macOS swaps
```

Each MiB less cache gives 1.5 MiB more room at a ratio of 2, because `unwired` grows as well. So: `cache = cache + (room - 600 - what is coming) / 1.5`.

`core/src/system.blood` today: free + purgeable + files − 500. When macOS has begun to compress, that is about 0, although nothing is wrong yet. Calculated for the quiet Mac: the guard would hold the cache at 2,200 instead
of 2,800, and with Safari open the fast mode would be gone. This depends on the 2.9 GB I assume for macOS, so it's the second thing to check on the Mac.

## Thresholds for the guard

| What | Value | Where it comes from |
|---|---|---|
| Room to keep (`guard.target_mb`), read as `room` above | **600 MB** | In the test the memory fell by up to 87 MB below the wanted reserve with a look each second [L]. × 1.9 for the faster M1 × 3 builds = 496, and some air |
| Looks at the readings | every **250 ms** while a tool runs, else 1 s | then it fell by 41 MB at most [L], so 234 for three builds on the Mac |
| Step down | at once, to the smallest size if the result is below the fast limit | result 1 |
| Step up | after **10 s** of calm, level 1, and only if the result is above the fast limit | refilling 2.5 GB takes 1.7 s at 1.5 GB/s; `next build` has pauses of a few seconds between its phases |
| Start of a known tool | its last peak must be smaller than `swap`, minus what running tools will still take; or nothing else runs and the cache is at its smallest | the edge where the SSD gets written |
| Peak of an unknown tool | 1,000 MB for Node, 750 MB for each Rust job | `next build` and `tsc` [L]; 3,020 / 4 [C] |
| Rust jobs | room with the smallest cache / 750, at least 1, at most **4** | same; `guard.workers` = 2 is needlessly slow with free memory |
| Emergency (`guard.critical_mb`) | level **4**, or more than **50 MiB/s** of swapouts for **2 s**, with the smallest cache. Not "300 MB available" | 50 MiB/s of compressed pages mean 100 MB/s that don't fit, and use up the 84 GB of a day in 27 minutes |
| Leak | unknown tool, above **1,500 MB**, larger at every look for **20 s**: pause it and ask | not end it: one `rustc` may reach 2.3 GB |
| Free disk to start something large (`guard.disk_mb`) | **3,000 MB** | one swap file of 1 GiB, about 1 GB of build output, the stored conversation |
| Free disk that is an emergency | **1,100 MB** (the guard has 700) | below 1 GiB macOS can't make a whole swap file any more |
| After sleep | a gap of more than 10 s between two looks forgets all timers | the guard already does this |
| Written to swap in a day | tell the owner at **40 GB** | half of 84 |

## The cases

Means over the whole case; builds start after 30 s, the link step after 40, the build beside the call after 60. "Fixed": the cache never changes. "Rule 1": `DESIGN.md` rule 1 with today's reading. "Proposed": this document [C].

| Case | | Tokens/s, mean and least | Swapped | Thrashing | Builds ready after |
|---|---|---|---:|---:|---:|
| 3 Node builds, 4 Chrome pages, 2 dev servers | fixed | 25.7, 21.1 | 8.1 GiB | 49 s | 96 s |
| | rule 1 | 3.7, 2.6 | 0.7 | 0 | 76 |
| | proposed | 4.1, 3.7 | 0 | 0 | 114, one after the other |
| The same with Safari | fixed | 26.0, 21.2 | 3.9 | 30 | 84 |
| | rule 1 | 3.8, 2.7 | 0.3 | 0 | 67 |
| | proposed | 23.5, 3.4 | 0.3 | 0 | 67 |
| `cargo build`, all cores | fixed, -j8 | 24.9, 21.5 | 12.0 | 68 | 240 |
| | rule 1, -j8 | 4.2, 2.7 | 0 | 0 | 158 |
| | proposed, -j4 | 21.1, 3.6 | 0 | 0 | 168 |
| Link step, 3 GB within 2 s | fixed | 26.4, 23.6 | 3.9 | 30 | 72 |
| | proposed | 24.1, 3.5 | 0 | 0 | 58 |
| `npm install` | fixed | 26.5, 24.7 | 0.2 | 0 | 80 |
| | proposed | 26.7, 25.5 | 0 | 0 | 73 |
| Leak, 50 MB a second | fixed | 25.8, 25.7 | 8.2 | 45 | |
| | proposed | 6.8, 3.8 | 0 | 0 | paused after 28 s |
| Video call in Chrome and a build | fixed | 25.1, 23.4 | 0.8 | 0, but slow all the time | 99 |
| | proposed | 23.2, 3.6 | 0 | 0 | 86 |
| Lid closed for an hour during a build | proposed | 23.6, 3.6 | 0 | 0 | 86 |
| `cargo build`, 300 MB left on the disk | fixed, -j8 | 26.8, 21.5 | full | | macOS ends it |
| | proposed, -j4 | 21.1, 3.6 | 0 | 0 | 168 |

- **Three builds, Chrome and the model at once** is the one wish of the requirements that doesn't fit without swapping about 0.7 GB. The owners can choose: Safari (or fewer heavy pages), builds one after the other, or a little swapping,
  which costs nothing noticeable if it stays at that. The last one is fastest.
- **A fixed cache looks best in tokens** because the engine's memory is the last that macOS touches. The builds and the rest of the Mac pay for it.
- **npm install** isn't a problem of memory but of 19,000 small files. Spotlight and backups then read them again. A `.metadata_never_index` file in the workspace's `node_modules` may help [A].
- **Video call:** its needs (2 GB, 1.5 cores) are assumed. The GPU is shared as well, which the calculation doesn't know. Use the engine's rest after each token there.
- **Sleep:** the memory stays as it is. A portable Mac also writes it to the SSD for a long sleep [Mx], up to 8 GB each time.
- **Full disk:** without swap macOS ends programs. The small cache is what keeps it away, so the guard should go there early when less than 3 GB are free.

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

## How sure is this

- With a compression ratio of 1.5, 1.8 GB wired, or 1.5 GB of rarely used memory instead of 0.9, the proposed levers still give no thrashing in any case, but the fast mode no longer fits beside Safari and two dev servers,
  and up to 2.4 GiB are swapped over all ten cases together (`--set`).
- The weakest numbers: what macOS takes, whether the engine's memory counts as wired, 145 ms for exact routing, the speed of the compressor, how often a program touches its memory (every 2 s).

**First on the Mac, in this order** (an hour): `vm_stat`, `sysctl vm.swapusage kern.memorystatus_vm_pressure_level` after a restart and with the engine loaded (is it wired?); tokens a second and
quality with `--cache-mib` 0, 1000, 1700, 2300, 2800; the same beside `yes > /dev/null` eight times; `/usr/bin/time -l` for a real `next build` and `cargo build -j4`; then put the numbers into `bench/cases.json`.
