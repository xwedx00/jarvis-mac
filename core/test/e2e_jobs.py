#!/usr/bin/env python3
"""End-to-end tests of what is shared between the user, `main` and helpers: whom an answer is for, limits, a new conversation, the journal.

    e2e_jobs.py PATH_TO_JARVIS [part of a test's name ...]
"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from e2e import *


def M(**k): return {"agent": "main", **k}
def H(**k): return {"agent": "helper", **k}


OK = M(when="", text="Ok.", once=False)
HANDS_IN = H(when="", calls=[call("finish", ok=True, note="n")], once=False)


def jobs(r): return r.ask("GET", "/jobs")[1]["jobs"]
def states(r): return [j["state"] for j in jobs(r)]
def heard(r, who="main"): return [m["content"] for m in r.messages(who) if m["role"] == "user"]
def tokens(text): return len(text) // 4


def with_helper(rules, settings=None, words="go", **job):
    """`main` gives one job when it hears `go`."""
    r = Run([M(when="^go", calls=[call("helper", **{"job": "one", **job})]), M(when="given to a helper", text="Started."), *rules], {"mode": "auto", **(settings or {})})
    r.mark = r.say(words)
    return r


# --- Whom an answer is for ---

def test_a_yes_for_main_deletes_nothing():
    r = Run([M(when="^go", calls=[call("helper", job="tidy", write=True)]), M(when="given to a helper", text="Shall I read you the news?"),
             H(when="tidy", calls=[call("shell", command="sleep 0.5; rm -rf ../precious")]), HANDS_IN, M(when="yes", text="Here is the news."), OK], {"mode": "auto"})
    os.mkdir(r.root + "/precious")
    m = r.say("go")
    a = r.events[r.of("ask", m)]
    assert "every time" in a["title"], a
    r.until(lambda e: e["type"] == "say" and "news?" in e["text"], m)
    k = r.say("yes")
    r.until(lambda e: e["type"] == "say" and e["text"] == "Here is the news.", k)
    assert os.path.exists(r.root + "/precious"), "the yes was meant for main"
    # Now it is read out.
    r.until(lambda e: e["type"] == "say" and "precious" in e["text"], k)
    # A mere yes isn't enough for that, and it says what would be.
    time.sleep(1.6)
    k = r.say("yes")
    r.until(lambda e: e["type"] == "say" and "yes, delete it" in e["text"], k)
    assert os.path.exists(r.root + "/precious"), "a mere yes"
    r.say("yes, delete it")
    time.sleep(0.3)
    assert os.path.exists(r.root + "/precious"), "nobody can have heard the question yet"
    time.sleep(1.6)
    r.say("Yes, delete it.")
    r.when(lambda: not os.path.exists(r.root + "/precious"), 5)
    r.close()


def test_other_words_do_not_answer_a_helper():
    r = with_helper([H(when="Job", calls=[call("ask", to="user", text="Which colour?", options=["Blue", "Red"])]), HANDS_IN, M(when="time", text="It is noon."), OK])
    r.of("ask", r.mark)
    k = r.say("Stop everything and tell me the time")
    r.until(lambda e: e["type"] == "say" and e["text"] == "It is noon.", k)
    assert states(r) == ["asking"] and any("Which colour?" in x and "j1" in x for x in heard(r)), heard(r)
    r.say("I'd like the red one, please")
    r.when(lambda: states(r) == ["returned"])
    assert any("The user answers: Red" in x for x in r.results("a1")), r.results("a1")
    r.close()


def test_main_passes_an_answer_on():
    r = with_helper([H(when="Job", calls=[call("ask", to="user", text="Which colour?", options=["Blue", "Red"])]), HANDS_IN,
                     M(when="like the sea", calls=[call("helper", id="J1", job="Blue")]), OK])
    r.of("ask", r.mark)
    r.say("What about something like the sea?")
    r.when(lambda: states(r) == ["returned"])
    assert any("Blue" in x for x in r.results("a1")) and any(e["type"] == "asked" for e in r.events)
    r.close()


def test_two_questions_keep_their_answers():
    r = Run([M(when="go", calls=[call("ask", text="Which colour?", options=["Blue", "Red"]), call("ask", text="How large?", options=["Small", "Large"])]), OK])
    m = r.say("go")
    r.when(lambda: len([e for e in r.events[m:] if e["type"] == "ask"]) == 2)
    r.say("Red"); r.say("Large")
    r.rests(m)
    assert r.results() == ["The user answers: Red", "The user answers: Large"], r.results()
    r.close()


# --- Limits ---

def test_two_finishes_in_one_message():
    r = with_helper([H(when="Job j1", calls=[call("finish", ok=True, note="A"), call("finish", ok=True, note="B")]), H(when="check failed", calls=[call("finish", ok=True, note="C")], once=False),
                     M(when="next", calls=[call("helper", job="two", write=True)]), HANDS_IN, OK], check="sleep 0.3; false", write=True)
    r.when(lambda: states(r) == ["failed"], 10)
    r.say("next")
    r.when(lambda: states(r) == ["failed", "returned"], 10)
    assert jobs(r)[0]["note"] == "C"
    r.close()


def test_two_questions_in_one_message():
    r = with_helper([H(when="Job", calls=[call("ask", to="main", text="Which wall?"), call("ask", to="main", text="Which colour?"), call("finish", ok=True, note="too soon")]),
                     M(when="asks you", calls=[call("helper", id="j1", job="The left one")]), HANDS_IN, OK])
    r.when(lambda: states(r) == ["returned"], 10)
    said = r.results("a1")
    assert "The left one" in said[0] and "one question" in said[1].lower() and jobs(r)[0]["note"] == "n", said
    r.close()


def test_the_first_call_of_a_message_counts():
    """The engine starts them at the same time, so this has to hold every time."""
    for _ in range(6):
        r = with_helper([H(when="Job", calls=[call("finish", ok=True, note="first"), *[call("finish", ok=True, note=f"late {k}") for k in range(5)], call("ask", to="user", text="Late?")]), HANDS_IN, OK], check="sleep 0.2")
        r.when(lambda: states(r) == ["returned"])
        assert jobs(r)[0]["note"] == "first" and not [e for e in r.events if e["type"] == "ask"], jobs(r)
        r.close()


def test_an_answer_in_words_does_not_leave_a_helper_waiting():
    r = with_helper([H(when="Job", calls=[call("ask", to="main", text="Which wall?")]), M(when="asks you", text="The left one."), HANDS_IN, OK], write=True)
    a = r.events[r.of("ask", r.mark)]
    assert a["title"] == "Which wall?", a
    assert sum("still waits" in x for x in heard(r)) == 1, heard(r)
    time.sleep(0.3)
    r.post("/answer", ask=a["ask"], text="The left one")
    r.when(lambda: states(r) == ["returned"])
    r.close()


def test_helpers_do_not_follow_each_other_without_end():
    r = Run([M(when="^go", calls=[call("helper", job="one")]), M(when="given to a helper", text="Started.", once=False), M(when="is handed in", calls=[call("helper", job="check it once more")], once=False), HANDS_IN, OK], {"mode": "auto"})
    r.say("go")
    time.sleep(4)
    n = len(jobs(r))
    assert 2 <= n <= 6, n
    time.sleep(1)
    assert len(jobs(r)) == n and any("Tell the user" in x for x in r.results()), r.results()[-1]
    # The user's words count anew.
    r.rules([M(when="again", calls=[call("helper", job="another")]), HANDS_IN, OK])
    r.say("again")
    r.when(lambda: len(jobs(r)) == n + 1)
    r.close()


# --- What a model writes ---

def test_yes_is_said_in_many_ways():
    r = Run([M(when="^go", calls=[call("helper", job=f"part {k}", check="test -d .") for k in "abcd"]), OK,
             H(when="part a", calls=[call("finish", ok="true", note="A.")]), H(when="part b", calls=[call("finish", ok=1, note=["one", "two"])]),
             H(when="part c", calls=[call("finish", note="C.")]), H(when="`ok`", calls=[call("finish", ok="yes", note="C again.")]), H(when="part d", calls=[call("finish", ok="false", note="D.")])], {"mode": "auto"})
    r.say("go")
    r.when(lambda: len(jobs(r)) == 4 and all(s in ("returned", "failed") for s in states(r)))
    # The calls of one message may start in any order.
    a, b, c, d = sorted(jobs(r), key=lambda j: j["title"])
    assert [(j["state"], j["checked"]) for j in (a, b, c, d)] == [("returned", True)] * 3 + [("failed", False)], jobs(r)
    assert "one" in b["note"] and "two" in b["note"] and c["note"] == "C again.", jobs(r)
    r.close()


def test_wrong_ids_and_missing_words():
    r = Run([M(when="^go", calls=[call("helper", job="read", id="logs")]), M(when="There is no job", calls=[call("helper", task="read the logs", id=None, write="true")]), M(when="given to a helper", calls=[call("helper", id="1")]), HANDS_IN, OK], {"mode": "auto"})
    r.say("go")
    r.when(lambda: states(r) == ["returned"] and len([x for x in r.results() if x]) == 3)
    said = r.results()
    assert "Leave `id` out" in said[0] and "`job` is missing" in said[2] and jobs(r)[0]["write"], said
    r.close()


def test_a_check_that_proves_nothing():
    r = with_helper([HANDS_IN, OK], check="true")
    r.when(lambda: states(r) == ["returned"])
    assert not jobs(r)[0]["checked"] and "proves nothing" in r.results()[0], (jobs(r), r.results())
    r.close()


def test_the_same_call_id_makes_another_job():
    r = Run([M(when="round", calls=[call("helper", job="look")], once=False), HANDS_IN, OK], {"mode": "auto"})
    for n in (1, 2, 3):
        r.rests(r.say(f"round {n}"))
        r.when(lambda: states(r) == ["returned"] * n)
        r.when(lambda: r.ask("GET", "/state")[1]["agents"][0]["state"] == "done" and sum(x.count("is handed in") for x in heard(r)) == n)
    r.close()


def test_letters_are_short():
    r = Run([M(when="^go", calls=[call("helper", job=n, write=True) for n in ("one", "two", "three")]), M(when="given to a helper", text="Started."),
             H(when="Job j1", calls=[call("ask", to="main", text="Which of these lines is right? " + "some line of the log 12345\n" * 1500)]),
             H(when="Job j2", calls=[call("write", path=f"a/long/folder/name/file{i}.txt", content="x") for i in range(60)]),
             H(when="Job j3", calls=[call("finish", ok=True, note="QUJD" * 6000)]), HANDS_IN, M(when="asks you", calls=[call("helper", id="j1", job="The first")]), OK], {"mode": "auto"})
    r.say("go")
    r.when(lambda: states(r) == ["returned"] * 3, 20)
    r.when(lambda: sum(x.count("is handed in") for x in heard(r)) == 3)
    for x in heard(r): assert tokens(x) < 700 * max(1, x.count("[jobs]")), (tokens(x), x[:200])
    assert any("and 52 more" in x and x.count("/file") == 8 for x in heard(r)), [x[-300:] for x in heard(r)]
    r.close()


def test_a_stopped_helper_goes_on():
    r = with_helper([H(when="Job", text="word " * 300, slow=0.02), HANDS_IN, M(when="carry on", calls=[call("helper", id="j1", job="Go on")]), OK])
    # The stand-in picks its answer by the last words, so `main` has to be done with the ones before.
    r.until(lambda e: e["type"] == "say" and e["text"] == "Started.", r.mark)
    r.until(lambda e: e["type"] == "text" and e["id"] == "a1", r.mark)
    r.post("/stop")
    r.until(lambda e: e["type"] == "agent" and e["id"] == "a1" and e["state"] == "frozen", r.mark)
    r.say("carry on with the helper")
    r.when(lambda: states(r) == ["returned"])
    assert any("stopped" in x and "j1" in x for x in heard(r)), heard(r)
    r.close()


def test_who_is_sent_back_gets_fresh_tries():
    r = with_helper([H(when="Job", text="I looked at it."), H(when="isn't over", text="Really."), H(when="isn't over", text="Yes."), H(when="sends you back", text="Let me think first."),
                     H(when="isn't over", calls=[call("shell", command="touch done.txt")]), H(when="Not done", calls=[call("finish", ok=True, note="n")]), H(when="Not done", calls=[call("finish", ok=True, note="n")]),
                     HANDS_IN, M(when="NOT done", calls=[call("helper", id="j1", job="Make done.txt first")]), OK], check="test -f done.txt", write=True)
    r.when(lambda: states(r) == ["returned"] and jobs(r)[0]["checked"], 15)
    r.close()


# --- A new conversation ---

LONG = " ".join(f"word{i}" for i in range(2500))


def test_a_new_conversation_knows_what_goes_on():
    r = with_helper([H(when="Job", calls=[call("shell", command="sleep 7")]), H(when="", calls=[call("finish", ok=True, note="Quote B is cheapest.")], once=False), M(when="tell me more", text="It is about paint. " + LONG), OK],
                    {"conversation.new_after_tokens": 2000}, words="go, compare the quotes of the three painters", job="Compare the three quotes in quotes.txt")
    r.rests(r.mark)
    r.rests(r.say("tell me more"))
    r.rests(r.say("Leave out the second one, please"))
    talk = [q for q in map(json.loads, r.requests()) if any("Leave out the second" in str(m["content"]) for m in q["messages"])][0]["messages"][1:]
    assert all(m["role"] == "user" for m in talk), talk
    said = "\n".join(m["content"] for m in talk)
    for part in ("Compare the three quotes", "j1", "tell me more", "It is about paint", "Leave out the second one"): assert part in said, (part, said)
    assert tokens(said) < 700, tokens(said)
    r.when(lambda: any("Quote B" in x for x in heard(r)))
    r.close()


def test_a_command_ends_after_the_conversation():
    r = Run([M(when="^go", calls=[call("shell", command="sleep 3; echo BUILD OK", background=True)]), M(when="background", text="The build runs. " + LONG), M(when="has ended.*BUILD OK", text="The build is done."), OK],
            {"mode": "auto", "conversation.new_after_tokens": 2000})
    r.rests(r.say("go"))
    m = r.say("Tell me when it is done")
    r.rests(m)
    assert any("sleep 3; echo BUILD OK" in x for x in heard(r)), heard(r)
    r.until(lambda e: e["type"] == "say" and e["text"] == "The build is done.", m, 10)
    m = r.say("and now")
    r.rests(m)
    assert r.spoken(m) == ["Ok."]
    r.close()


def test_a_result_is_not_lost_when_the_conversation_is_full():
    r = with_helper([H(when="Job", calls=[call("shell", command="sleep 0.5")]), H(when="", calls=[call("finish", ok=True, note="The leak is in pump.c.")], once=False),
                     M(when="is handed in", status=400, text="context too long"), M(when="pump", text="It is the pump."), OK])
    r.until(lambda e: e["type"] == "say" and e["text"] == "It is the pump.", r.mark)
    said = [json.loads(q)["messages"] for q in r.requests()][-1]
    assert sum(str(x["content"]).count("Note: The leak is in pump.c") for x in said) == 1 and "assistant" not in [x["role"] for x in said], said
    r.close()


# --- The journal ---

def line(seq, kind, job, **more): return json.dumps({"seq": seq, "kind": kind, "job": job, **more}, separators=(",", ":")) + "\n"


def life(n):
    """The four lines of a job that came back."""
    s, j = n * 4 - 3, f"j{n}"
    return [line(s, "job", j, key=f"k{n}", parent="main", text=f"look at part {n}", check="", write=False, folder="/w", priority=5), line(s + 1, "start", j, attempt=1),
            line(s + 2, "finish", j, attempt=1, key="f", note=f"It is all there, number {n}."), line(s + 3, "end", j, state="returned", checked=False, note=f"It is all there, number {n}.", key="f", evidence="", letter="", text="")]


def test_a_long_journal_starts_at_once():
    r = Run([OK])
    r.stop()
    with open(r.home + "/journal.jsonl", "w") as f:
        for n in range(1, 25001): f.writelines(life(n))
    began = time.time()
    r.start(wait=False)
    took = time.time() - began
    assert len(jobs(r)) == 40 and jobs(r)[-1]["job"] == "j25000"
    assert os.path.getsize(r.home + "/journal.jsonl") < 100_000
    print(f"      100,000 lines: {took:.2f} s", flush=True)
    # A build for development isn't optimised.
    assert took < (10 if os.path.getsize(JARVIS) > 12_000_000 else 1.5), took
    r.close()


def test_a_torn_line_costs_only_itself():
    r = Run([OK])
    r.stop()
    lines = [l for n in range(1, 7) for l in life(n)]
    # Once with its end lost, once with the next line right behind it.
    lines[9] = lines[9][:20] + "\n"
    lines[17] = lines[17][:25]
    with open(r.home + "/journal.jsonl", "w") as f: f.write("".join(lines) + '{"seq":99,"kin')
    r.start(wait=False)
    assert [j["job"] for j in jobs(r)] == [f"j{n}" for n in range(1, 7)] and set(states(r)) == {"returned"}, jobs(r)
    assert any(c["kind"] == "bad" and "journal" in c["title"].lower() for c in r.ask("GET", "/state")[1]["cards"])
    kept = [f for f in os.listdir(r.home) if f.startswith("journal-damaged")]
    assert len(kept) == 1 and open(f"{r.home}/{kept[0]}").read().startswith("".join(lines[:9]))
    r.stop(); r.start(wait=False)
    assert set(states(r)) == {"returned"} and len([f for f in os.listdir(r.home) if f.startswith("journal-damaged")]) == 1
    r.close()


def test_a_journal_that_cannot_be_written():
    r = with_helper([M(when="more", calls=[call("helper", job="two")]), H(when="Job", calls=[call("shell", command="sleep 1")]), HANDS_IN, OK])
    r.rests(r.mark)
    path = r.home + "/journal.jsonl"
    before = open(path).read()
    os.remove(path); os.mkdir(path)
    r.when(lambda: states(r) == ["returned"], 10)
    r.of("error", 0)
    r.until(lambda e: e["type"] == "say" and "journal" in e["text"], 0)
    r.say("more")
    r.when(lambda: "journal" in r.results()[-1])
    assert len(jobs(r)) == 1
    os.rmdir(path)
    with open(path, "w") as f: f.write(before)
    r.when(lambda: '"returned"' in open(path).read(), 5)
    r.stop(signal.SIGKILL)
    r.start(wait=False)
    assert states(r) == ["returned"], jobs(r)
    r.close()


def main():
    wanted = sys.argv[2:]
    tests = [(n, f) for n, f in globals().items() if n.startswith("test_") and f.__code__.co_filename == __file__ and (not wanted or any(w in n for w in wanted))]
    bad = 0
    for name, f in tests:
        began = time.time()
        try:
            f()
            print(f"ok    {name[5:].replace('_', ' ')}  ({time.time() - began:.1f} s)", flush=True)
        except Exception:
            bad += 1
            print(f"FAIL  {name[5:].replace('_', ' ')}", flush=True)
            traceback.print_exc(limit=-2)
    print(f"{len(tests) - bad} of {len(tests)} passed")
    for r in RUNS:
        # Only what a failed test left behind, by the numbers of the processes that it started.
        if r.proc and r.proc.poll() is None: r.proc.kill()
        try: pid = r.engine_pid()
        except (OSError, ValueError): continue
        if alive(pid) and r.fake.encode() in open(f"/proc/{pid}/cmdline", "rb").read(): os.kill(pid, signal.SIGKILL)
    sys.exit(1 if bad else 0)


if __name__ == "__main__": main()
