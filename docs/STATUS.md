# Status (for whoever continues, person or agent)

Updated 31 December 2026.

| Part | Where | State |
|---|---|---|
| Engine: smol-metal with the K/V cache on disk, stored conversations, Qwen's own block index | `engine/`, `engine/docs/kv-on-disk.md` | written; tests in `engine/tests/run.sh` pass on Linux; compiles for arm64 macOS; never run on a Mac |
| Engine gives memory back while running (`resize`) | `engine/src/core/expert_cache.h` | to do |
| Core in Blood: agents, tools, board, memory, guard, HTTP | `core/` | being written |
| Screen | `screen/` (`index.html?demo`) | first version; to be rebuilt around the conversation |
| Mac app: window, microphone, voice | `app/` | being written |
| Builds on GitHub's Macs | `.github/workflows/mac.yml`, `scripts/build_engine.sh`, `engine/tests/metal_smoke.mm` | waiting for a first run |
| Setup for any agent | `AGENTS.md`, `scripts/setup.sh` | to do |

Blood compiler for development on Linux: release v0.0.28 of github.com/anomalyco/blood, unpacked into `.tools/blood`.
