# The memory of the assistant

About 7 ms for each token read: finding must not cost a model call, and each line has to earn its place.

## What others measured (second half of 2026)

- With only valid facts stored, BM25 with names equals the best ranker (0.1 ms); embeddings bring nothing (18 ms). Without ending old facts 70 % of prompts show an outdated value. Rules assign facts better than models. "No answer" is only recognized by the kind of answer wanted. [Stale, Misattributed, or Late](https://arxiv.org/abs/2610.10265)
- When few lines fit, well chosen raw lines match facts extracted by a model. [Sharma, Lall](https://arxiv.org/abs/2609.34227)
- Subject + relation as key, with an end date: almost no outdated answers (authors' own small test). [MemStrata](https://arxiv.org/abs/2606.26511)
- Over 71 % of delivered memories were irrelevant. [Delivered, Not Used](https://arxiv.org/abs/2611.01718)
- No kind of store wins everywhere: [Harness the Memory](https://arxiv.org/abs/2608.15008)
- LoCoMo, hit in 10: Mem0 0.73, Letta 0.66, Graphiti 0.59 to 0.66, BM25 0.62 (one vendor's test). [Xylos](https://github.com/Xylos-Labs/agent-memory-benchmark)
- Planted memories worked in up to 85 to 100 % of attacks; labels alone fail with some models, enforcement by the program held. [Trojan Hippo](https://arxiv.org/abs/2605.01970), [Ask, Forget, Repair](https://arxiv.org/abs/2611.36401)

The 91 to 95 % on LongMemEval that Hindsight and [Mem0](https://mem0.ai/blog/mem0-the-token-efficient-memory-algorithm) report are their own figures (seen in search results only); I found no independent repetition.

## What we built

No embeddings, no graph. In `~/.jarvis/memory/`:

- `days/*.md`: every word, only added to. The truth.
- `index/*.idx`: one for each finished month, made from the days; made anew when damaged or outdated.
- `facts.jsonl`: a change ends the old fact. Two values without a sign of change both stay, and the user is asked.
- `core.md`: your own lines, then the most important facts, at most 150 tokens.

**Finding:** BM25-like weights over word stems, word groups, names, days ("last Tuesday"), freshness, the lines just before and after, one step along the facts ("my dentist" is Dr Sayeed), and the kind of answer: a phone number needs digits. At most 4 lines, 120 tokens; unsure ones are marked.

**Safety, enforced by the program:** a fact needs its words in what the *user* said in that very line. Answers given after reading something foreign are never offered unasked and never learned from.

**Learning:** at most 25 lines per idle job. The model adds cues, words somebody may ask with later.

**Forgetting** removes facts, lines (spoken and written digits) and index after a yes. Backups stay.

## Measured

Four made-up years, 2,724 lines, 440 questions, written by a model that didn't know the code. a, b, c served for tuning; **d was measured only when the weights were final.** Claude Haiku 5.5 played the learning model, not Qwen.

| Answer within 4 lines | a | b | c | **d** |
|---|---|---|---|---|
| facts by the set's author | 72 % | 65 % | 64 % | **63 %** |
| facts learned with our prompt | 77 % | 75 % | 61 % | **61 %** |

- On d a second model judged 67 % answerable and 1 case of 110 misleading. Facts 16/18, changed 15/18, names 10/14, days 9/14, former values 3/6, **quite different words 1/20**.
- One `recall` in other words: **78 %** on d, different words 12/20.
- Never said: 9 of 15 still got lines, mostly harmless. Ordinary messages: 28 of 361.
- Threshold, all sets: 0.25 finds 272 of 380 and shows lines for 51 of 60 unanswerable; **0.35: 260 and 42**; 0.45: 232 and 27.
- Parts (a to c): neighbours 5 points, word groups 3, cues 2, following facts 1.

| 200 lines a day | pieces | question, median (95 %) | whole process |
|---|---|---|---|
| 1 day | 531 | 0.06 ms (0.2) | 3 MB |
| 1 month | 6,342 | 0.3 ms (1.7) | 4 MB |
| 5 years | 366,350 | 10 ms (40) | 5 MB |

Five years of other talk around a and d cost 2 and 4 points. Measured on a busy Linux laptop, not on the Mac.

## Changing it

`core/test/memory/run.sh [a b c d | speed]` repeats all this. In `recall.blood`: `MemoryLimits`, word groups `ALIKE`. In `facts.blood`: `RELATIONS`, the prompt `LEARN_SYSTEM`. By hand: `jarvis memory search|list|forget|export|check`. Next: a small table of word vectors.
