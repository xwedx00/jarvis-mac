# The first hour on a real Mac

Nothing of this has run on a Mac before you. This is the order that finds the most in the least time, for a person or an agent. Write down what you see; every step says
what it decides. Keep `mode` on "ask" and don't press "Always" until the last step is done.

| | Do | It should | If not |
|---|---|---|---|
| 1 | `./install.sh --yes --big none 2>&1 \| tee ~/jarvis-install.txt` | end with "Ready." after about 25 minutes | the lines after `STOP:` and `~/.jarvis/logs/setup.log` say where; compiler errors in `app/` or `engine/` are the most likely |
| 2 | `cd ~/.jarvis/source; clang++ -std=c++17 -O2 -fobjc-arc -framework Metal -framework Foundation engine/tests/metal_smoke.mm -o /tmp/smoke && /tmp/smoke ~/.jarvis/bin/engine/shaders` | say `ok` for every kernel | a kernel that does not compile or computes something else: `engine/kernels/` |
| 3 | `~/Applications/Jarvis.app/Contents/MacOS/Jarvis --self-test` | speak into a buffer and understand itself, with milliseconds | Phonon may fail on the Neural Engine; it then says which place it uses |
| 4 | Open the app, space twice, "What time is it?" | answer with Dory within some seconds | `~/.jarvis/logs`, `scripts/doctor.sh` |
| 5 | `jarvis models add qwen4 --as big`, then `jarvis models prepare` | 21.8 GB, then some minutes of measuring | it goes on where it stopped |
| 6 | `~/.jarvis/bin/engine/bin/smol-kvcheck` with the model file (its help shows the options) | the same words with the conversation in memory and on the SSD | stop here: `engine/docs/kv-on-disk.md` |
| 7 | `smol-bench MODEL.gguf --mode sizes --cache-mib 2800`, then `--mode routing` (in the same folder) | speed at each cache size, equal answers in exact mode; quality of `balanced`, `fast`, `auto` | these numbers replace the calculated ones in `docs/LOAD.md` and `engine/docs/memory-and-speed.md` |
| 8 | `vm_stat 1` and `sysctl vm.swapusage kern.memorystatus_vm_pressure_level` with the engine loaded | show whether the engine counts as wired memory | put the numbers into `bench/cases.json`, run `python3 bench/mac_sim.py --check` |
| 9 | `python3 bench/stress.py`, then with `--rust`, then `--real` | five times `ok` | the table shows which: Jarvis, the builds or the Mac |
| 10 | `python3 core/test/real_model.py` (its first lines explain the options) | tell how many tasks the models get right | the prompt: `core/src/prompt.blood` |
| 11 | AirPods in and out while it speaks, lid closed for ten minutes, "stop" in the middle of a sentence, a build started by hand | stay calm | `app/mac/Audio.swift`, `core/src/balance.blood` |

Then tell the others: an issue in the repository with the output of steps 1, 2, 7 and 9 is worth more than anything we could calculate.
