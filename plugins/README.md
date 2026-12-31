# Plugins to begin with

One of each kind, small enough to be read in a minute and copied. `jarvis plugins add plugins/NAME` puts one into Jarvis.

| | Kind | What it does | Needs |
|---|---|---|---|
| `mac` | program | volume, apps, reminders, clipboard, notifications | a Mac |
| `web` | program | a web page as clean text | Python 3 |
| `notes` | MCP server | notes as Markdown files in `~/Jarvis/Notes` | Python 3 |
| `packages` | OpenCode plugin | newest version of an npm, PyPI, crates or brew package | Bun, or Node 22.15 |
| `change-jarvis` | skill | how to change Jarvis itself | nothing |

Python 3 comes with Apple's command line tools. How to write your own: [docs/PLUGINS.md](../docs/PLUGINS.md).
