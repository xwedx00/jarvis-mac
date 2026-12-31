#!/usr/bin/env python3
"""End-to-end tests: the real program against the fake engine. Development only; needs nothing but Python.

    e2e.py PATH_TO_JARVIS [part of a test's name ...]
"""
import http.client, json, os, re, shutil, signal, socket, subprocess, sys, tempfile, threading, time, traceback

HERE = os.path.dirname(os.path.abspath(__file__))
JARVIS = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else ""


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def alive(pid):
    try:
        with open(f"/proc/{pid}/stat") as f: return f.read().rsplit(")", 1)[1].split()[0] != "Z"
    except OSError: return False


RUNS = []


class Run:
    """One Jarvis with a fake engine that it starts itself."""

    def __init__(self, rules=(), settings=None, env=None, engine=None, resume=True):
        self.root = tempfile.mkdtemp(prefix="jarvis-e2e-")
        self.home, self.ws, self.fake = (os.path.join(self.root, d) for d in ("home", "ws", "fake"))
        for d in (self.home, self.ws, self.fake): os.mkdir(d)
        self.port, self.engine_port = free_port(), free_port()
        self.env, self.events, self.proc, self.stream = dict(env or {}), [], None, None
        self.rules(rules)
        command = engine or [sys.executable, os.path.join(HERE, "fake_engine.py"), "--port", str(self.engine_port), "--dir", self.fake]
        with open(os.path.join(self.home, "config.json"), "w") as f:
            json.dump({"engine": {"command": command, "url": f"http://127.0.0.1:{self.engine_port}", "ready_timeout_s": 20}}, f)
        if settings:
            with open(os.path.join(self.home, "settings.json"), "w") as f: json.dump(settings, f)
        RUNS.append(self)
        self.start()

    def rules(self, rules):
        with open(os.path.join(self.fake, "rules.json.new"), "w") as f: json.dump(list(rules), f)
        os.replace(os.path.join(self.fake, "rules.json.new"), os.path.join(self.fake, "rules.json"))
        if os.path.exists(os.path.join(self.fake, "used.json")): os.remove(os.path.join(self.fake, "used.json"))

    def start(self, wait=True):
        self.err = open(os.path.join(self.root, "err.txt"), "a")
        self.proc = subprocess.Popen([JARVIS, "--port", str(self.port), "--home", self.home, "--workspace", self.ws, "--print-url"], stdout=subprocess.PIPE, stderr=self.err, env={**os.environ, **self.env}, text=True)
        assert "?t=" in self.proc.stdout.readline(), "it didn't start"
        with open(os.path.join(self.home, "token")) as f: self.token = f.read().strip()
        mark = len(self.events)
        self.listen()
        h = self.until(lambda e: e["type"] == "hello", mark)
        if wait and self.events[h]["engine"]["state"] != "ready": self.until(lambda e: e["type"] == "engine" and e["state"] == "ready", h)

    def listen(self):
        def read(conn):
            try:
                for line in conn.getresponse():
                    if line.startswith(b"data: "): self.events.append(json.loads(line[6:]))
            except (OSError, http.client.HTTPException, ValueError): pass
        conn = http.client.HTTPConnection("127.0.0.1", self.port)
        conn.request("GET", f"/events?t={self.token}")
        self.stream = threading.Thread(target=read, args=(conn,), daemon=True)
        self.stream.start()

    def stop(self, sig=signal.SIGTERM):
        if self.proc.poll() is None:
            self.proc.send_signal(sig)
            self.proc.wait(30)
        self.err.close()

    def ask(self, method, path, body=None, token=True, headers=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        h = {"X-Jarvis-Token": self.token} if token is True else {"X-Jarvis-Token": token} if token else {}
        conn.request(method, path, json.dumps(body) if body is not None else None, {**h, **(headers or {})})
        r = conn.getresponse()
        raw = r.read()
        conn.close()
        try: return r.status, json.loads(raw)
        except ValueError: return r.status, raw

    def post(self, path, **body):
        status, answer = self.ask("POST", path, body)
        assert status == 200, (path, body, status, answer)
        return answer

    def say(self, text, to=None):
        mark = len(self.events)
        self.post("/say", text=text, **({"to": to} if to else {}))
        return mark

    def until(self, test, since=None, seconds=20):
        """Waits for an event and gives its place."""
        i, end = len(self.events) if since is None else since, time.time() + seconds
        while time.time() < end:
            while i < len(self.events):
                if test(self.events[i]): return i
                i += 1
            assert self.proc.poll() is None, "jarvis ended: " + open(os.path.join(self.root, "err.txt")).read()[-800:]
            time.sleep(0.01)
        raise AssertionError("nothing came; the last events: " + json.dumps([e for e in self.events[-12:]], indent=1)[-3000:])

    def when(self, test, seconds=10):
        """Waits for something that no event tells."""
        end = time.time() + seconds
        while time.time() < end:
            if test(): return
            time.sleep(0.02)
        raise AssertionError("it didn't happen")

    def of(self, kind, since=0, **fields):
        return self.until(lambda e: e["type"] == kind and all(e.get(k) == v for k, v in fields.items()), since)

    def rests(self, since, who="main", seconds=20):
        return self.until(lambda e: e["type"] == "agent" and e["id"] == who and e["state"] in ("done", "failed"), since, seconds)

    def text(self, since=0, who="main"):
        return "".join(e["delta"] for e in self.events[since:] if e["type"] == "text" and e["id"] == who and not e.get("think"))

    def spoken(self, since=0): return [e["text"] for e in self.events[since:] if e["type"] == "say" and e["text"]]

    def requests(self):
        try:
            with open(os.path.join(self.fake, "requests.jsonl")) as f: return [l.rstrip("\n") for l in f]
        except OSError: return []

    def messages(self, who="main"):
        status, a = self.ask("GET", f"/agents/{who}")
        assert status == 200, a
        return a["messages"]

    def results(self, who="main"): return [c["result"] for m in self.messages(who) for c in m.get("calls", [])]

    def engine_pid(self):
        with open(os.path.join(self.home, "engine.pid")) as f: return int(f.readline())

    def check_growth(self):
        """Every request of an agent begins with the one before it, byte for byte."""
        last = {}
        for r in self.requests():
            d = json.loads(r)
            m = d["messages"]
            who = m[0]["content"][:40] + (m[1]["content"][:80] if len(m) > 1 else "")
            raw = r[r.index('"messages":[') + 12:]
            body = raw[:json.JSONDecoder().raw_decode("[" + raw)[1] - 2]
            old = last.get(who)
            assert old is None or body.startswith(old), ("a request doesn't extend the one before", old[-200:], body[-200:])
            last[who] = body
        return len(last)

    def close(self):
        try: pid = self.engine_pid()
        except OSError: pid = 0
        self.stop()
        assert not pid or not alive(pid), "the engine is still there"
        shutil.rmtree(self.root, ignore_errors=True)


def call(name, **args): return {"name": name, "args": args}


# --- one agent ---

def test_question_gives_text_and_speech():
    r = Run([{"when": "hello", "think": "hm", "text": "Hi there. I read `/tmp/a/b.txt` for you!\n```\ncode. here\n```\nDone"}])
    m = r.say("hello")
    r.rests(m)
    assert r.text(m).startswith("Hi there.") and "code. here" in r.text(m)
    assert r.spoken(m) == ["Hi there.", "I read b.txt for you!", "Done"], r.spoken(m)
    ns = [e["n"] for e in r.events[m:] if e["type"] == "say"]
    assert ns == sorted(ns) and [e for e in r.events[m:] if e["type"] == "say"][-1]["end"]
    assert any(e["type"] == "text" and e.get("think") and e["delta"] == "hm" for e in r.events)
    t = r.events[r.of("turn", m)]
    assert t["wrote"] > 3 and t["read"] > 0
    assert json.loads(r.requests()[0])["reasoning_effort"] == "none"
    r.close()


def test_tools_wait_for_a_yes():
    r = Run([{"when": "go", "text": "Ok.", "calls": [call("shell", command="echo made > made.txt; echo out")]},
             {"when": "out", "calls": [call("read", path="made.txt")]},
             {"when": "made", "text": "It ran."},
             {"when": "again", "calls": [call("shell", command="touch no.txt")]},
             {"when": "said no", "text": "Fine, I won't."}])
    m = r.say("go")
    a = r.events[r.of("ask", m)]
    time.sleep(0.2)
    assert a["kind"] == "allow" and a["detail"].startswith("echo made") and not os.path.exists(r.ws + "/made.txt")
    r.post("/answer", ask=a["ask"], yes=True)
    r.rests(m)
    ends = [e for e in r.events[m:] if e["type"] == "tool" and e["phase"] == "end"]
    assert [e["ok"] for e in ends] == [True, True] and "It ran." in r.text(m)
    assert any(e["type"] == "tool" and e["phase"] == "out" and "out" in e["out"] for e in r.events)
    tools = r.results()
    assert "out" in tools[0] and "made" in tools[1], tools
    m = r.say("again")
    r.of("ask", m)
    r.say("no")
    r.rests(m)
    assert not os.path.exists(r.ws + "/no.txt") and "Fine" in r.text(m)
    assert r.ask("POST", "/answer", {"ask": a["ask"], "yes": True})[0] == 400
    r.check_growth()
    r.close()


def test_always_is_kept():
    r = Run([{"when": "one", "calls": [call("shell", command="ls -a")]}, {"when": "", "text": "A."},
             {"when": "two", "calls": [call("shell", command="ls -a")]}, {"when": "", "text": "B."},
             {"when": "four", "calls": [call("shell", command="git push --dry-run")]}, {"when": "", "text": "D."}, {"when": "five", "calls": [call("shell", command="git push --dry-run")]}, {"when": "", "text": "E."},
             {"when": "three", "calls": [call("shell", command="ls -a; rm -rf ../x")]}, {"when": "no", "text": "C."}])
    m = r.say("one")
    a = r.events[r.of("ask", m)]
    assert "ls" in a["always"]
    r.post("/answer", ask=a["ask"], yes=True, always=True)
    r.rests(m)
    r.stop(); r.start()
    m = r.say("two")
    r.rests(m)
    assert not [e for e in r.events[m:] if e["type"] == "ask"] and "B." in r.text(m)
    for words in ("four", "five"):
        m = r.say(words)
        a = r.events[r.of("ask", m)]
        assert "git push" in a["title"] and not a["always"], a
        # Not even a yes for good that the screen makes up lasts.
        r.post("/answer", ask=a["ask"], yes=True, always=True)
        r.rests(m)
    m = r.say("three")
    a = r.events[r.of("ask", m)]
    assert "every time" in a["title"] and not a["always"], a
    r.post("/answer", ask=a["ask"], yes=False)
    r.rests(m)
    r.close()


def test_files_edit_and_diff():
    r = Run([{"when": "go", "calls": [call("write", path="sub/a.txt", content="one\ntwo\n"), call("edit", path="sub/a.txt", oldString="two", newString="2"), call("edit", path="sub/a.txt", oldString="zzz", newString="2"), call("nope"), {"name": "read", "args": "{bad"}]},
             {"when": "", "text": "Ok."}])
    m = r.say("go")
    r.rests(m)
    assert open(r.ws + "/sub/a.txt").read() == "one\n2\n"
    diffs = [e for e in r.events[m:] if e["type"] == "diff"]
    assert [(d["add"], d["del"]) for d in diffs] == [(2, 0), (1, 1)] and ["-", "two"] in diffs[1]["lines"]
    ends = [e["ok"] for e in r.events[m:] if e["type"] == "tool" and e["phase"] == "end"]
    assert sorted(ends) == [False, False, False, True, True], ends
    for q in r.requests():
        for x in json.loads(q)["messages"]:
            for c in x.get("tool_calls", []): json.loads(c["function"]["arguments"])
    r.close()


def test_outside_and_links_ask():
    r = Run([{"when": "go", "calls": [call("write", path="link/x.txt", content="a")]}, {"when": "said no", "calls": [call("read", path="../secret.txt")]}, {"when": "said no", "text": "Ok."}])
    os.mkdir(r.root + "/outside"); os.symlink(r.root + "/outside", r.ws + "/link")
    m = r.say("go")
    a = r.events[r.of("ask", m)]
    assert "/outside/" in a["detail"], a
    r.post("/answer", ask=a["ask"], yes=False)
    b = r.events[r.until(lambda e: e["type"] == "ask" and e["ask"] != a["ask"], m)]
    r.post("/answer", ask=b["ask"], yes=False)
    r.rests(m)
    assert not os.path.exists(r.root + "/outside/x.txt")
    r.close()


def test_words_interrupt_an_answer():
    r = Run([{"when": "long", "text": "One two three. " * 200, "slow": 0.02}, {"when": "stop that", "text": "Sorry."}])
    m = r.say("long")
    r.of("say", m)
    k = r.say("stop that")
    r.until(lambda e: e["type"] == "text" and "Sorry" in e["delta"], k)
    r.rests(k)
    roles = [x["role"] for x in r.messages()]
    assert roles == ["user", "assistant", "user", "assistant"], roles
    assert "One two" in r.messages()[1]["content"] and any(e["type"] == "hush" for e in r.events[k:])
    r.check_growth()
    r.close()


def test_words_let_a_command_go_on():
    r = Run([{"when": "go", "calls": [call("shell", command="sleep 4; echo finished")]}, {"when": "how is it", "text": "Still at it."}, {"when": "finished", "text": "Now it's done."}], {"mode": "auto"})
    m = r.say("go")
    r.of("agent", m, state="tool")
    k = r.say("how is it")
    r.until(lambda e: e["type"] == "say" and e["text"] == "Still at it.", k, 3)
    r.until(lambda e: e["type"] == "say" and e["text"] == "Now it's done.", k)
    r.check_growth()
    r.close()


def test_stop_ends_talk_and_commands():
    r = Run([{"when": "go", "calls": [call("shell", command="echo $$ > pid; sleep 60")]}, {"when": "go on", "text": "Here."}], {"mode": "auto"})
    m = r.say("go")
    r.when(lambda: os.path.exists(r.ws + "/pid"))
    time.sleep(0.2)
    pid = int(open(r.ws + "/pid").read())
    r.post("/stop")
    r.rests(m)
    time.sleep(0.3)
    assert not alive(pid)
    m = r.say("go on")
    r.rests(m)
    assert "Here." in r.text(m)
    r.close()


def test_time_limit_and_what_is_left_behind():
    r = Run([{"when": "go", "calls": [call("shell", command="sleep 60 & echo $! > pid; echo hi"), call("shell", command="echo $$ > late; echo a; sleep 30", timeout=1000)]}, {"when": "", "text": "Ok."}], {"mode": "auto"})
    m = r.say("go")
    r.rests(m, seconds=10)
    tools = r.results()
    assert "hi" in tools[0] and "background" in tools[1], tools
    r.stop()
    time.sleep(0.3)
    assert not alive(int(open(r.ws + "/pid").read())) and not alive(int(open(r.ws + "/late").read()))
    r.close()


def test_restart_goes_on():
    for resume in (True, False):
        r = Run([{"when": "go", "calls": [call("shell", command="echo x >> count; sleep 60")]}, {"when": "started anew", "text": "I'll check first."}], {"mode": "auto", "resume": resume})
        m = r.say("go")
        r.when(lambda: os.path.exists(r.ws + "/count"))
        time.sleep(0.2)
        engine = r.engine_pid()
        r.stop(signal.SIGKILL)
        assert alive(engine)
        r.start()
        assert not alive(engine), "the old engine is still there"
        if not resume:
            a = [e for e in r.events if e["type"] == "hello"][-1]["agents"][0]
            assert a["state"] == "frozen" and a["why"], a
            time.sleep(0.3)
            r.post("/thaw", id="main")
        r.until(lambda e: e["type"] == "say" and "check first" in e["text"], 0)
        assert open(r.ws + "/count").read() == "x\n"
        r.check_growth()
        r.close()


def test_foreign_requests_are_refused():
    r = Run()
    ours = {"Host": f"127.0.0.1:{r.port}"}
    assert r.ask("GET", "/state")[0] == 200
    assert r.ask("GET", "/state", token="0" * 64)[0] == 401
    assert r.ask("GET", "/state", token=None)[0] == 401
    assert r.ask("GET", f"/state?t={r.token}", token=None)[0] == 401
    assert r.ask("GET", "/", token=None)[0] == 401
    assert r.ask("GET", f"/?t={r.token}", token=None)[0] == 200
    assert r.ask("POST", "/say", {"text": "x"}, headers={"Origin": "http://evil.example"})[0] == 403
    assert r.ask("POST", "/say", {"text": "x"}, headers={"Origin": f"http://127.0.0.1:{r.port}"})[0] == 200
    assert r.ask("GET", "/state", headers={"Host": "evil.example"})[0] == 403
    assert r.ask("GET", "/state", headers={"Host": f"evil.example:{r.port}"})[0] == 403
    for path in ("/../home/token", "/%2e%2e/token", "/.git/config", "/x"): assert r.ask("GET", path)[0] == 404
    assert os.stat(r.home).st_mode & 0o777 == 0o700
    for d, _, files in os.walk(r.home):
        assert os.stat(d).st_mode & 0o077 == 0, d
        for f in files:
            if f not in ("config.json", "settings.json"): assert os.stat(os.path.join(d, f)).st_mode & 0o077 == 0, f
    r.close()


def test_events_replay():
    r = Run([{"when": "", "text": "One. Two.", "once": False}])
    m = r.say("a")
    r.rests(m)
    seen = r.events[m]["seq"]
    def get(q, headers=()):
        s = socket.create_connection(("127.0.0.1", r.port))
        s.sendall(f"GET /events?t={r.token}{q} HTTP/1.1\r\nHost: localhost:{r.port}\r\n{''.join(headers)}\r\n".encode())
        time.sleep(0.3); s.setblocking(False); raw = s.recv(1 << 20).decode(); s.close()
        return [json.loads(l[6:]) for l in raw.split("\n") if l.startswith("data: ")]
    stored = [e for e in r.events if e["seq"] > seen and e["type"] not in ("level",)]
    assert [e["seq"] for e in get(f"&since={seen}")] == [e["seq"] for e in stored]
    assert [e["seq"] for e in get("", [f"Last-Event-ID: {seen}\r\n"])] == [e["seq"] for e in stored]
    assert get("")[0]["type"] == "hello" and get("&since=5")[0]["type"] == "hello"
    r.close()


def test_a_screen_that_does_not_read_is_dropped():
    r = Run()
    s = socket.create_connection(("127.0.0.1", r.port))
    s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4096)
    s.sendall(f"GET /events?t={r.token} HTTP/1.1\r\nHost: localhost:{r.port}\r\n\r\n".encode())
    for _ in range(40): r.post("/heard", text="word " * 60000, final=False)
    s.settimeout(3)
    try:
        while s.recv(1 << 20): pass
        gone = True
    except ConnectionResetError: gone = True
    except socket.timeout: gone = False
    assert gone, "it is still connected"
    r.close()


# --- the engine ---

def test_engine_dies_in_an_answer():
    r = Run([{"when": "go", "text": "a b c d e f", "die_after": 3}, {"when": "go", "text": "Whole again."}])
    m = r.say("go")
    r.rests(m)
    assert "Whole again." in r.text(m) and "Whole again." in r.messages()[-1]["content"]
    r.rules([{"when": "^x$", "text": "a b c d", "die_after": 1, "once": False}, {"when": "fine", "text": "Good."}])
    m = r.say("x")
    f = r.events[r.rests(m)]
    assert f["state"] == "failed" and f["why"], f
    m = r.say("fine")
    r.rests(m)
    assert "Good." in r.text(m)
    r.close()


def test_engine_reports_errors():
    r = Run([{"when": "mid", "text": "a b c", "error_after": 2}, {"when": "mid", "text": "Ok now."}, {"when": "status", "status": 500, "text": "oops"}, {"when": "status", "text": "Ok again."}, {"when": "full", "status": 400, "text": "context too long"}, {"when": "new", "text": "Fresh."}])
    for words, want in (("mid", "Ok now."), ("status", "Ok again.")):
        m = r.say(words)
        r.rests(m)
        assert want in r.text(m)
    n = len(r.requests())
    m = r.say("full")
    assert "context too long" in r.events[r.rests(m)]["why"] and len(r.requests()) == n + 1
    m = r.say("new")
    r.rests(m)
    assert len(r.messages()) == 2, "a full conversation begins anew"
    r.close()


def test_engine_that_never_starts():
    root = tempfile.mkdtemp(prefix="jarvis-e2e-")
    with open(root + "/config.json", "w") as f: json.dump({"engine": {"command": ["/bin/sh", "-c", "echo no model here; exit 3"], "url": "http://127.0.0.1:9"}}, f)
    r = Run.__new__(Run)
    r.root = r.home = root; r.ws = root + "/ws"; r.fake = root; os.mkdir(r.ws)
    r.port, r.env, r.events = free_port(), {}, []
    r.start(wait=False)
    m = r.say("hello")
    f = r.events[r.rests(m)]
    assert f["state"] == "failed" and "no model here" in f["why"], f
    r.stop()
    shutil.rmtree(root)


def test_only_one_runs_per_home():
    r = Run()
    out = subprocess.run([JARVIS, "--home", r.home, "--port", str(free_port()), "--print-url"], capture_output=True, text=True)
    assert out.returncode == 0 and f":{r.port}/?t={r.token}" in out.stdout
    assert subprocess.run([JARVIS, "--home", r.home, "--port", str(free_port())], capture_output=True).returncode == 1
    r.close()


def test_settings():
    r = Run([{"when": "", "text": "Ok.", "once": False}])
    other = r.root + "/other"; os.mkdir(other)
    r.post("/settings", mode="auto", workspace=other)
    assert r.ask("GET", "/settings")[1]["mode"] == "auto"
    assert r.ask("POST", "/settings", {"workspace": "/"})[0] == 400 and r.ask("POST", "/settings", {"nope": 1})[0] == 400
    r.rests(r.say("hi"))
    assert other in json.loads(r.requests()[-1])["messages"][0]["content"]
    r.stop(); r.start()
    assert r.ask("GET", "/settings")[1]["mode"] == "auto"
    r.close()


def main():
    wanted = sys.argv[2:]
    tests = [(n, f) for n, f in globals().items() if n.startswith("test_") and (not wanted or any(w in n for w in wanted))]
    bad = 0
    for name, f in tests:
        began = time.time()
        try:
            f()
            print(f"ok    {name[5:].replace('_', ' ')}  ({time.time() - began:.1f} s)", flush=True)
        except Exception:
            bad += 1
            print(f"FAIL  {name[5:].replace('_', ' ')}", flush=True)
            traceback.print_exc(limit=-3)
    print(f"{len(tests) - bad} of {len(tests)} passed")
    for r in RUNS:
        # Only what a failed test left behind, by the numbers of the processes that it started.
        if r.proc and r.proc.poll() is None: r.proc.kill()
        try: pid = r.engine_pid()
        except (OSError, ValueError): continue
        if alive(pid) and r.fake.encode() in open(f"/proc/{pid}/cmdline", "rb").read(): os.kill(pid, signal.SIGKILL)
    sys.exit(1 if bad else 0)


if __name__ == "__main__": main()
