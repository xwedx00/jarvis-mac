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
