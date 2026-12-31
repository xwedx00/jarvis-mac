# What this has to be

The machine is fixed: a 13-inch MacBook Pro with M1 and 8 GB. The language model is fixed: Qwen4-35B-A3B, no second one.

1. **An assistant you talk to.** The conversation is the centre, not sessions and not code. Voice first, typing always works.
2. **A very light harness, written in Blood.** Files, commands, search, processes: the standard tools and nothing more built in.
   Everything else is connected when it's needed: MCP servers and skills. Exceptions, because the hardware is small: the
   **memory layer** and the **orchestration** are our own and part of the harness.
3. **Agents work like people on an issue tracker.** The orchestrator writes issues. An agent claims one, and nobody else can.
   Agents comment, ask each other, hand in results; the orchestrator reads, accepts or sends back. Nothing is done twice, also
   after a crash.
4. **Everything runs at the same time.** Several Node builds, dev servers and three or four browser pages while the model is loaded. The
   model may fall to two tokens a second, but it stays alive and knows what is going on. When a build ends it speeds up again. The Mac
   never freezes. Agents with low priority are frozen first and come back by themselves.
5. **Speech in and out run on the Mac with our own local models.** English is enough. The voice has to sound good.
6. **The screen shows results, not machinery.** What was made, what went well, what went wrong, what needs an answer. Questions have
   options to click, a place to type, and can be answered by voice. No numbers without a use. Code is there when you ask for it.
   It looks like the interfaces in films and is still quick to use.
7. **Measured, attacked, measured again.** After it works: find the slow parts, find the bugs, try to break it.
8. **Any AI agent can set it up** from a clone, and it is ready to be shown to others.

## Added on 31 December, 10:15

9. **Nothing is taken for granted.** Issues as on GitHub were an example. The way agents work together is chosen after comparing real
   alternatives; if nothing fits, we build our own in Blood.
10. **Compilers too.** What happens when agents build Rust and every core is at 100 %? Thrashing has to be calculated from the real specifications of
    this Mac (SSD, memory, processor), not estimated, and then provoked and handled.
11. **Levers for the owners.** A settings page where they can trade speed against quality and tokens, set the thresholds, decide whether the model
    slows down or stops while builds run, and optionally let a small model of about 4B answer small tasks.
12. **The screen has to be redone.** The first version looks generic. Study good designs first.

## Added on 31 December, 10:40

13. **A small second model, on by default:** NVIDIA Nemotron Labs Dory 2.0 4B (22 December 2026), which runs a shared block of layers one to four times per token. It
    takes over when Qwen 4 is put to sleep and answers small things. It comes with the installer. The assistant has to know when to use it, with how many
    loops, and when not. It can be switched off. (This replaces "one language model only".)
14. **One installer** that checks the Mac, fetches, builds and sets up everything, and checks itself. Large models are chosen: by family, by Hugging Face address, by file, or by
    a text to give to a coding agent. Fine-tuned versions of Qwen 4 must work as well. A finished Mac package if possible.
15. **Everything the command line can do, the app can do.** All parameters of the engines and of the harness on settings pages, each with a "?" that leads to its explanation.
16. **Documented so that Claude or Qwen can change it:** where a thing is, why it is there, why it was built like this.
17. **Speaking comes first.** Space twice, or the hot key: at that moment the models and all running work stand still, the voice models get the Mac, and there is no noticeable
    delay. When the person has finished or mutes the microphone, everything goes on where it was.
18. **OpenCode's harness in Blood is the base,** and plugins as in DeepSeek Harness are the way to extend it.
19. The look: a unique voice assistant, not a fantasy film. Useful first, beautiful at the same time.

## Added on 31 December, 12:00

20. **Character:** a very sophisticated joker. Witty, puns, plain words, always respectful and loyal. Reacts to everything with a little something, sometimes only a laugh.
    Finds a way instead of saying no.
21. **Voice:** the kind of voice that a film butler of a machine has: calm, British, dry. A licensed voice, not a copy of a real actor.
