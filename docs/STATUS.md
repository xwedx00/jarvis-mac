# Status (for whoever continues, person or agent)

Updated 31 December 2026, 11:00. **Nothing has run on a Mac yet.** Open work: `docs/BACKLOG.md`.

| Part | Where | State |
|---|---|---|
| Engine for Qwen 4: K/V cache on the SSD, gives memory back while running | `engine/` | tests in `engine/tests/run.sh` pass on Linux; compiles for arm64 macOS against stand-in headers; bug and speed round under way |
| Engine for Dory 2.0 | `scripts/build_dory.sh` | NVIDIA's branch of llama.cpp, pinned; not built yet |
| Core in Blood | `core/` | first version answers, uses tools and asks for permission with a stand-in engine (3 MB); being moved onto ocb's engine |
| Guard, two models, settings | `core/src/{guard,keeper,models,settings,system}.blood` | being written |
| Memory of the assistant | `core/src/{recall,facts,days}.blood` | being written |
| Screen | `screen/` | first version rejected; three rivals in `screen/rival-*` are being judged |
| Mac app and voice | `app/` | written; logic tested on Linux; the Mac part only checked against stand-ins |
| Installer | `install.sh`, `scripts/setup.sh` | tested from start to end with stand-ins (`scripts/test_setup.sh`) |
| GitHub's Macs | `.github/workflows/` | written, never ran |

Blood compiler for development on Linux: `scripts/get_blood.sh`.
