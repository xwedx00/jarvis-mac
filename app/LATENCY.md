# How long each step may take

The app measures every step of a conversation. **The numbers here are expectations, nobody has measured them on the M1 with 8 GB yet.** They
are for a Mac whose language model holds still, because the microphone is open. A step that takes half as long again is logged as `SLOW`.
The expectations are also in `mac/Steps.swift`; change both.

| step | from | to | expected | why |
|---|---|---|---|---|
| `open` | key, second Space or button | the first sound from the microphone | 120 ms | the engine is prepared and only has to start. After Space it already runs since the first press: under 25 ms. Not with wireless headphones: opening their microphone spoils their sound, so it waits for the second press. Hands-free starts echo cancellation: about 500 ms, once |
| `notice` | the first sound of a voice | the sentence is open and Jarvis is silent | 130 ms | 0.1 s of sound, one buffer of 21 ms |
| `words` | the first sound of a voice | the first words on the screen | 850 ms | read again every 0.7 s, about 0.15 s each time |
| `turn` | the last sound | the sentence is taken as finished | 400 ms | 0.35 s of silence, then Smart Turn; up to 2 s when it hears that more will come |
| `text` | finished, or the key let go | the final words | 200 ms | Parakeet reads the whole sentence once more |
| `voice` | the `say` event | the first sound of the answer | 150 ms | 0.25 s of sound in stock, made about ten times faster than it plays. About 600 ms more when Phonon isn't loaded |
| `hush` | somebody speaks | Jarvis is silent | 10 ms | the player is paused, nothing is waited for |
| `mute` | mute key or button | the microphone is off | 20 ms | the engine is stopped |
| `load` | window opened, or memory free again | recognition is loaded and has read a second of silence | 1500 ms | nobody waits for it |

`POST /mic {open: true}` leaves before the sound device is touched and overtakes everything that waits (`logic/Outbox.swift`).

The first word is never cut: the last 0.5 s before the key, the second Space or the first noticed sound belong to the sentence, as far
as the microphone was running by then. With `{do: "standby", on: true}` it always runs; macOS then shows its orange dot all the time.

## Reading the real numbers

```sh
log stream --predicate 'subsystem == "local.jarvis.app" && category == "steps"'            # live
log show --last 1h --predicate 'subsystem == "local.jarvis.app" && category == "steps"'    # afterwards
```

The same steps are signposts: in Instruments the template "Logging" shows them next to the processor and the Neural Engine.
