# What is different from ocb

Taken from https://github.com/DanielOu1208/ocb, commit e74da8054840bad4ebf21724f10aae27fe0c1462 (MIT, see LICENSE): the folder `engine/`
without its tests and without `run.blood`, and `json.blood`. `support.blood` holds the few helpers of the other files that the
engine calls. The terminal screen isn't here.

For Blood 0.0.28:
- `index.blood`, `search.blood`: `walk` gives paths as `OsPath` now. `next_entry` turns them into texts.
- `agents.blood`: `run_title` came from `run.blood`.

Ours, all behind `Setup.helm` (without one the engine behaves as before):
- `helm.blood` is new: the line for the one model, holding sessions, the system text and tools of a session, and tools that
  the program around the engine carries out.
- `core.blood`: `Setup.helm`; `Slot.halt`, which ends only the reply that is coming in; shorter waits before a retry.
- `core_listen.blood`: a request waits in `Hub.enter` for the model. A cut reply is dropped and asked for again. A model on this computer
  gets one more try after a failure instead of ten.
- `core_turn.blood`: `model_call` takes the system text and the tools of the session's profile.
- `core_tools.blood`: a call waits while its session is held.
- `core_settings.blood`, `toolbox.blood`: the tools of `Maker.Host`.
- `core_allow.blood`: what `jarvis.never_free` names is asked about even when it was allowed for good.
- `files.blood`: `read` gives at most 400 lines or 16 KB instead of 2,000 lines or 50 KB.
- `model.blood`: a server on this computer may be silent for two hours instead of five minutes, because it reads long prompts slowly.
- `settings.blood`: with `JARVIS_SETTINGS_ONLY` in the environment only our own settings folder is read, never that of a project.
- `jobs.blood`: a command waits in `Hub.may_begin` until the program lets it start, and gets words in front of it and more
  environment from there. What a command leaves behind in its process group ends with it.
- `jobs.blood`, `core_allow.blood`: a command may run inside a fence of the system (`StartWord.fenced`). When it fails with the words of a
  refusal, the model is told so, and the same command is asked about when it comes again.
- `jobs.blood`: a line of an output that looks like one of our own notes to the model is marked as the command's.
- `session_api.blood`: `POST /api/session/ID/cut`.
