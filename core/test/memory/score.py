"""Counts what a replay found: score.py SET_DIR OUT.jsonl [bad]   With `bad` the misses are shown."""
import collections, json, sys

questions = {q["n"]: q for q in map(json.loads, open(sys.argv[1] + "/questions.jsonl"))}
lines = [json.loads(l) for l in open(sys.argv[2])]
hints = {x["n"]: x for x in lines if "n" in x}
ordinary = [x for x in lines if "ordinary" in x]
kinds = collections.defaultdict(lambda: [0, 0])
wrong = shown = 0
for n, q in questions.items():
    hint = hints[n]["hint"].lower()
    has = lambda words: any(w.lower() in hint for w in words)
    k = kinds[q["kind"]]
    k[1] += 1
    if q["kind"] == "none":
        k[0] += not hint
        shown += bool(hint)
        ok = not hint
    else:
        ok = has(q["need"])
        k[0] += ok
        wrong += not ok and has(q["wrong"])
    if not ok and len(sys.argv) > 3: print(f"-- {n} [{q['kind']}] {q['at'][:10]} {q['q']}  needs {q['need']}\n{hints[n]['hint']}")
print("  ".join(f"{k} {a}/{b}" for k, (a, b) in kinds.items()))
found, of = (sum(v[i] for k, v in kinds.items() if k != "none") for i in (0, 1))
print(f"found {found}/{of} = {100 * found / of:.1f} %; a wrong value without the right one: {wrong}; lines although nothing was ever said: {shown}/{kinds['none'][1]}; "
      f"{sum(x['tokens'] for x in hints.values()) / len(hints):.0f} tokens a question; {len(ordinary)} ordinary messages got a hint")
