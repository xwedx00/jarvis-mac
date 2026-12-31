# The bridge between the page and the Mac app

The page runs without the app too. `window.webkit?.messageHandlers?.jarvis` is missing then: hide everything about voice.

The app accepts messages only from the main frame of `http://127.0.0.1:<port>`. Unknown messages are ignored.

## Page to app

`window.webkit.messageHandlers.jarvis.postMessage(message)`

| message | what happens |
|---|---|
| `{do: "talk", on: true}` (or without `on`) | like pressing the talk key: Jarvis falls silent, the microphone opens |
| `{do: "talk", on: false}` or `{do: "stopTalking"}` | like letting go: what was said is sent. Under 0.3 s it is thrown away, so a tap on the ball can send `handsFree` afterwards |
| `{do: "microphone", on?}` | `true` opens the microphone for one sentence; a pause ends it, sends it and closes the microphone. `false`: finished now, send it. Without `on` it toggles. Space pressed twice does this by itself |
| `{do: "mute", on?}` | the microphone is off at once, and what was said until then is sent. Hands-free goes on when it is unmuted. If Jarvis is speaking in hands-free, macOS shows its orange dot until Jarvis has finished, but the microphone is deaf. Without `on` it toggles |
| `{do: "cancel"}` | forgets what was just said and closes the microphone; Jarvis goes on speaking if it was interrupted. Good for Escape |
| `{do: "standby", on}` | the microphone always runs, so that not even a word spoken together with the key is cut. Only the last half second is kept, in memory. Off by default, because macOS shows its orange dot then |
| `{do: "handsFree", on: true \| false}` | the microphone stays open, a pause of 0.9 s ends a sentence. Without `on` it toggles |
| `{do: "voices"}` | answers with `voices` |
| `{do: "setVoice", id?, rate?, sample?}` | `id` from the list, `""` for the best one. `rate` 0.5 to 2, 1 is normal; without effect while `canChangeRate` is false. What is left out stays. `sample`: a sentence to try it with. Kept between starts |
| `{do: "getModels"}` | downloads our own speech models (about 580 MB) and prepares them, which takes some minutes. What is there already is skipped. Watch `models`; a failure arrives as `problem`, and `getModels` tries again |
| `{do: "openVoiceSettings", pane?}` | opens System Settings. `pane`: `"voices"` (default), `"microphone"`, `"speech"`, `"dictation"` |
| `{do: "chooseWorkspace"}` | shows the folder dialog, answers with `workspace`. Nothing comes back when it is cancelled |
| `{do: "chooseFile", for?}` | shows the file dialog, for example for a model file, answers with `file` |
| `{do: "openLink", url}` | opens an `http` or `https` address in the browser. Ordinary links do that by themselves |
| `{do: "state"}` | answers with `native` |

## App to page

The app calls `window.jarvisNative(event)`. Define it before the `load` event; right after `load` the app sends the first
`native`. When it isn't defined the event is dropped, `{do: "state"}` brings it again.

**`native`**, after every change, always with all fields:

```js
{ type: "native",
  listening: false,        // it is the user's turn: the key is held, the microphone was opened, or hands-free noticed speech
  handsFree: false,        // the microphone is open all the time, unless muted
  muted: false,
  standby: false,
  speaking: false,         // sentences are playing or about to
  voice: "phonon.Spencer",  // the id in use, also when it was chosen by itself. "" when there is none
  voiceName: "Spencer",
  quality: "premium",      // "premium" | "enhanced" | "default"
  rate: 1,
  canChangeRate: false,    // our own voices have one speed, those of the Mac can change it
  models: { speechIn: "ready", speechOut: "loading", progress: 0.42 },
  engines: { speechIn: "parakeet", speechOut: "apple" },   // who works right now
  key: "⌥Space",           // the global keys, "" when a key could not be had
  muteKey: "⌃⌥M",
  permission: { microphone: "unknown", speech: "unknown" },
  problem: null }          // or { text: "The microphone is not allowed.", pane: "microphone" }
```

- `models.speechIn` and `models.speechOut`: `"missing"` (offer `getModels`), `"loading"` (being downloaded and prepared),
  `"ready"` (on this Mac; loaded when needed, unloaded when unused for ten minutes; when memory gets short the voice goes at once, recognition only after the
  language model has been parked for two minutes).
  `progress`: 0 to 1 for both together, `null` when nothing is loading. It can stand still for some minutes, also at 1, while the
  Mac translates the models for its Neural Engine: say so.
- `engines.speechOut`: `"phonon"`, `"phonon-cpu"` (the Neural Engine refused it) or `"apple"`; `engines.speechIn`: `"parakeet"` or
  `"apple"`. The Mac's own ones work until the models are there, and the Mac's voice also when Phonon has failed for good. The app also sends
  this to the core: `POST /voice {speechIn, speechOut}` after `hello` and after every change.
- `permission.*`: `"unknown"` (the Mac asks at the first use), `"granted"`, `"denied"`, and for speech also `"unavailable"` (our
  model is missing and Dictation is switched off in the keyboard settings). Our own model needs no permission for speech.
- `problem`: one sentence to show, and the `pane` for `openVoiceSettings` that solves it, or `pane: null`. Typing always works.

**`voices`**: `{ type: "voices", list: [{ id, name, language, quality, best: true }] }`, the best first. Exactly one
has `best: true`: the one used when the user has chosen none. It is the list of the voice in use, ours or the Mac's, and comes
again by itself when that changes. Joke voices are left out.

**`workspace`**: `{ type: "workspace", workspace: "/Users/me/code" }`. The page sends it on with `POST /settings`; the app doesn't.

**`file`**: `{ type: "file", file: "/Users/me/model.gguf", for: "" }`, with the `for` of the question.

## Space

The app listens for Space in the page before the page does. Twice within 350 ms opens the microphone, unless there is text in the field
with the cursor or a button has the focus; blanks typed on the way are taken out again. The page never sees the second press.

**In the app a page must do nothing at all when Space is pressed shortly: no `talk`, and above all no `handsFree`. Otherwise two presses
open the microphone and leave it open.** Only holding Space, longer than 0.35 s, may send `talk`.

When the page is loaded again, the window is closed or another window gets the keyboard while the page holds `talk`, the app lets go by
itself.

## What the page does not have to do

- `POST /mic`: the app tells the core when to stand still and when to go on.
- `/heard`, `/say` after speaking and `/level` come from the app. When the user speaks over Jarvis the app falls silent by itself, and
  `/say` ends the old answer; `POST /stop` would freeze the helpers too, so only "Be Quiet" in the menu sends it.
  The page sees them as events like everybody else.
- The window has no title bar, but its three buttons lie over the page: keep the top left 80 x 28 px empty. The top 28 px of the
  whole window move it, so nothing to click belongs there.
- Links to anything but the core open in the browser.
