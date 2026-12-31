# The fibre

One bundle of glass fibres in a dark room. Its near end is yours, its far end is Jarvis. Light runs through it, and what the light does is what is going on.

## What a colour means

| light | meaning |
|---|---|
| amber | you: your voice, your turn, the answers you can give, what you have changed |
| white | Jarvis with the large model. It carries all colours |
| green | Jarvis with the small model. It carries one |
| red | this broke. The tear sparks once and then hangs dark |
| dark glass | nobody is there; one ember is left while the model sleeps |

Nothing else is coloured. The room stays dark, because glass is only seen by the light in it, and because a dark picture is calm for the eyes.

## What the shape means

It shakes with a voice. It ties itself into a knot while Jarvis thinks, and beside the knot stands what is being done. It parts into one strand per helper; the one that has the model is bright, a waiting one is dark. It
sags under a build. It ends in the answers to a question: each answer has a cut face of its own, and your light runs to the one you point at. Finished things hang from it and are lit from above. Older work is a knot further away.

Nothing moves without an event: a pulse is a word that has just arrived, a slow model sends them one at a time.

## Decisions

- **Avenir Light for what is said.** Its round letters are drawn like the cut face of a fibre, and in Light a large word is as thin as a lit thread. Avenir Next for what is small, Menlo for code. All three are on every Mac. On Linux URW Gothic stands in.
- **Real depth.** The near end is large and out of focus, the far end small and dim, so your side and Jarvis's side differ without a word.
- **The light reaches the text.** The large words are brightest where the fibre passes them, and finished things have a lit upper edge.
- **One thing at a time, large.** The finished page itself stands on the screen, not a message about it. What works, what does not yet, and what needs you are three plain lines beside it.
- **Questions and failures look the same where you decide:** numbered answers at the ends of strands. A number counts only with Enter while the line has text, and an answer counts only when the question was on the screen for 0.3 seconds.
- **No gauges.** The only bar is the one of a download.

## What it costs

`glass.js`, WebGL2 without a library. 30 fibres are bent in the vertex shader, the light is worked out per corner, the glow is one wide ribbon per strand, added on top. No blur passes, no second picture. At most 1.5 pixels per
point, 30 frames a second, and no frame at all while nothing happens.

Measured on 31 December 2026 on an Intel UHD graphics chip (24 units, running at its lowest clock, 300 MHz), 2160x1350 pixels: about 10 ms per frame. By raw arithmetic power an M1 needs 0.5 to 1.5 ms for the same. That is an estimate; it has not been
measured on a Mac. The canvas takes about 35 to 45 MB (colour, depth, the copies of the browser).

Without WebGL, and with the setting "Draw the fibre plainly", the same shapes are drawn once with a 2D pen, thin lit lines that stand still apart from a voice. With reduced motion no light travels either.

## Files

| | |
|---|---|
| `main.js` | state, events, which scene it is and where everything stands, keys, connection |
| `glass.js`, `shapes.js` | the drawing; the shapes it takes |
| `pages.js`, `settings-basic.js` | settings, models, plugins, earlier; a list of settings for a core that sends none |
| `text.js` | the text of the model as elements, never as HTML |
| `demo.js`, `demo/` | `?demo=<scene>`, with `&still`, `&dory`, `&plain` |
| `test/run.mjs [CORE]` | the screen in a real browser against a stand-in core, and against the real one |
| `test/contrast.mjs` | contrast of every text against the ground it really stands on, and texts that collide |

The judged rival designs and their sources: `screen/rival-a/WHY.md`, `rival-b`, `rival-c`.
