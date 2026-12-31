---
name: change-jarvis
description: Change Jarvis itself, or give it a new plugin
---

# Changing Jarvis

First decide what it is:

- **It can do something new** (a service, a program, a habit): a plugin. Nothing of Jarvis is touched.
- **It behaves differently** (speed, limits, permissions, voice): a setting. `jarvis settings list WORD` finds it, `jarvis settings set KEY VALUE` changes it.
- **It is wrong inside**: the source.

## A plugin

1. `jarvis plugins new NAME program` writes one that works to `~/.jarvis/plugins/NAME`. Instead of `program`: `skill` for instructions, `mcp` for a server.
2. Change `plugin.json` (`about`, `tools`, `may`) and the file beside it. Ask for as little in `may` as it needs: `write` names folders, `net` is the network, `apps` other apps. With `net` it sees only its own files; `reads` names more, such as `"workspace"`.
3. `jarvis plugins check NAME` says what is wrong. Repeat until it says `ok`.
4. `jarvis plugins use NAME.TOOL '{"field": "value"}'` calls it as you would. Look at what comes back.
5. It works from now on, without a restart: `use {name: "NAME"}`. Its first use asks the user, and so does the first one after each change of its files. Tell them in one sentence what it does or what you changed.

Everything about plugins is in `docs/PLUGINS.md` of the source.

## The source

1. Ask the user where the clone lies, if you don't know. Read `AGENTS.md` there, then the document of the part: `docs/DESIGN.md` says why it is as it is.
2. Change as little as possible. The core is Blood: read the guide in `.tools/blood/share` first, because what you remember of the language may be older.
3. Run the tests of that part: `core/test/run.sh`, `engine/tests/run.sh` or `app/tests/run.sh`. They need no model.
4. Show the user the change. They decide whether it is built and used. Never replace the running program by yourself.
