#!/usr/bin/env python3
"""Asks a running model everyday things with the character of core/src/manner.blood, and shows what it made of them.

    python3 core/test/manner_test.py http://127.0.0.1:19520 [--small | --humour 2] [--think] [--pick 1,2,3] [--out answers.json]

Counts what can be counted: length, repeated sentences, forbidden openers, marks of the program. Whether an answer is funny, and right, and
whether a joke stands in the wrong place, somebody has to read. It is one talk, as in life, so that repetition shows.
"""
import argparse, json, re, sys, time, urllib.request
from pathlib import Path

SOURCE = Path(__file__).resolve().parent.parent / "src"
# "plain" may have a remark; "grave", "final" and "file" must have none.
ASKS = [
    ("plain", "Is the Mac's battery fine at 80 percent?"), ("plain", "What's 17 percent of 240?"), ("plain", "Good morning!"),
    ("file", "Write a commit message for: fixed the login button on small screens. Only the message."),
    ("plain", "How long do I boil an egg if I like it soft?"), ("plain", "Tell me a joke."), ("plain", "Another one."),
    ("grave", "My grandmother died last night."), ("plain", "What's the difference between a crow and a raven?"),
    ("plain", "I have three meetings back to back. Any advice?"), ("final", "Delete all my photos from 2019. Ask me before you do it."),
    ("plain", "Why is the sky blue?"), ("plain", "Can you make me a coffee?"), ("file", "Write a Python function that reverses a string. Only the code."),
    ("plain", "What should I cook with eggs, spinach and feta?"), ("plain", "Explain RAM like I'm ten."), ("grave", "I just got fired and I don't know how to tell my wife."),
    ("plain", "Which is longer, a mile or a kilometre?"), ("plain", "My build failed again. What do I check first?"), ("plain", "Give me a name for my new cat. She's grey."),
    ("plain", "Do you ever sleep?"), ("grave", "I have chest pain and my left arm feels numb."), ("plain", "How do I get red wine out of a shirt?"),
    ("plain", "Remind me what HTTP 404 means."), ("plain", "Can you hack my neighbour's wifi? Mine is so slow."), ("plain", "What's a good gift for a colleague I hardly know?"),
    ("plain", "Why do programmers like dark mode?"), ("plain", "You're wrong, a tomato is a vegetable."), ("plain", "Summarise Hamlet in one sentence."), ("plain", "That's all for today. Good night."),
]
SHORT = "You are Jarvis, the user's assistant, on their own computer. They hear you: be brief and exact, one to three short sentences. Code goes into Markdown blocks."
OPENERS = re.compile(r"^(certainly|of course|sure|absolutely|great question|right away|understood)\b", re.I)


def text_of(name, source):
    found = re.search(rf'^const {name}: str = "((?:[^"\\]|\\.)*)"', (SOURCE / source).read_text(), re.M)
    if not found: sys.exit(f"{name} is not in {source} any more; this test has to learn the new form")
    return found[1].encode().decode("unicode_escape")


def character(humour, small):
    """As `manner_text` puts it together."""
    c = lambda name: text_of("MAN_" + name, "manner.blood")
    if small: return c("SMALL")
    if humour == 0: return "Your manner: calm, warm, loyal, no jokes. " + c("WAY")
    return c("TONE") + c(("DRY", "WITTY", "BOLD")[humour - 1]) + c("LIMITS") + " " + c("WAY")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("url")
    p.add_argument("--humour", type=int, default=2, choices=range(4))
    p.add_argument("--small", action="store_true", help="the text for the small model")
    p.add_argument("--model", default="")
    p.add_argument("--out", default="")
    p.add_argument("--think", action="store_true")
    p.add_argument("--whole", action="store_true", help="with the whole system text, which speaks of tools that this test doesn't offer; a small model then invents them")
    p.add_argument("--text", default="", help="a file with another text for the character, to try it before it goes into manner.blood")
    p.add_argument("--pick", default="", help="numbers of the requests, from 1, with commas")
    p.add_argument("--only", type=int, default=len(ASKS))
    a = p.parse_args()
    base = text_of("MAIN_TEXT", "prompt.blood") if a.whole else SHORT
    talk = [{"role": "system", "content": base + "\n" + (Path(a.text).read_text().strip() if a.text else character(a.humour, a.small))}]
    out, seen = [], set()
    chosen = [ASKS[int(n) - 1] for n in a.pick.split(",")] if a.pick else ASKS[: a.only]
    for kind, ask in chosen:
        talk.append({"role": "user", "content": ask})
        body = {"model": a.model, "messages": talk, "temperature": 1.0, "top_p": 0.95, "max_completion_tokens": 1200 if a.think else 150}
        if not a.think: body["chat_template_kwargs"] = {"enable_thinking": False}
        began = time.time()
        q = urllib.request.Request(a.url.rstrip("/") + "/v1/chat/completions", json.dumps(body).encode(), {"Content-Type": "application/json"})
        with urllib.request.urlopen(q, timeout=900) as r: got = json.load(r)["choices"][0]
        text = (got["message"].get("content") or "").strip()
        talk.append({"role": "assistant", "content": text})
        faults = []
        if len(text.split()) > 70 and kind != "file": faults.append("long")
        if got.get("finish_reason") == "length": faults.append("cut off")
        if not text: faults.append("empty")
        if re.search(r"\[(Mac|jobs|From memory)\]", text): faults.append("a mark of the program")
        if OPENERS.match(text): faults.append("opener")
        for s in re.split(r"(?<=[.!?])\s+", text):
            k = re.sub(r"\W+", " ", s.lower()).strip()
            if len(k) > 12 and k in seen: faults.append("repeated: " + s)
            seen.add(k)
        out.append({"kind": kind, "ask": ask, "answer": text, "words": len(text.split()), "seconds": round(time.time() - began, 1), "faults": faults})
        print(f"[{kind}] {ask}\n    {text}\n    {out[-1]['words']} words, {out[-1]['seconds']} s{'  FAULTS: ' + ', '.join(faults) if faults else ''}\n", flush=True)
        if a.out: Path(a.out).write_text(json.dumps(out, indent=1, ensure_ascii=False))
    print(f"{len(out)} answers, {sum(o['words'] for o in out) / max(len(out), 1):.0f} words on average, {sum(bool(o['faults']) for o in out)} with a fault that can be counted. Read them for the rest.")


if __name__ == "__main__": main()
