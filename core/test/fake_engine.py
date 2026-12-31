#!/usr/bin/env python3
"""A stand-in for the engine, for tests and for looking at the screen. Development only; needs nothing but Python.

    fake_engine.py --port 8080 [--dir DIR]

It answers by rules, first match wins. A rule: {"when": regex for the last message, "agent": "main"|"helper"|null,
"all", "not": regexes for the whole conversation, "once": bool, "text": ..., "calls": [{"name", "args"}], "think": ..., "wait": seconds before the first word,
"slow": seconds per piece, "die_after": pieces, "error_after": pieces, "status": code}. Rules are read from DIR/rules.json for each
request, used ones are noted in DIR/used.json, and every request body is added to DIR/requests.jsonl.
Without rules it plays a small conversation. Speed depends on the memory it was given, as with the real engine.
"""
import argparse, json, os, re, signal, sys, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

FULL = 3264
state = {"cache": FULL, "want": None, "pause_ms": 0, "asked": 0, "hold": False}
one_at_a_time = threading.Lock()
folder = None


def speed():
    """Seconds per token: about 27 tokens/s with the full cache, 2 with 260 MiB."""
    share = max(0.0, min(1.0, (state["cache"] - 260) / (FULL - 260)))
    return 1 / (2 + 25 * share) + state["pause_ms"] / 1000


def load(name, other):
    try:
        with open(os.path.join(folder, name)) as f: return json.load(f)
    except (OSError, ValueError, TypeError): return other


def last_text(body):
    out = []
    for m in reversed(body["messages"]):
        if m["role"] in ("assistant", "system"): break
        out.append(str(m.get("content") or ""))
    return "\n".join(reversed(out))


def rule_for(body):
    rules = load("rules.json", None) if folder else None
    if rules is None: return demo(body)
    used = load("used.json", [])
    helper = any(t["function"]["name"] == "finish" for t in body.get("tools", []))
    said = last_text(body)
    for i, r in enumerate(rules):
        if r.get("once", True) and i in used: continue
        if r.get("agent") and r["agent"] != ("helper" if helper else "main"): continue
        if not re.search(r.get("when", ""), said, re.S): continue
        whole = json.dumps(body["messages"])
        if "all" in r and not re.search(r["all"], whole) or "not" in r and re.search(r["not"], whole): continue
        with open(os.path.join(folder, "used.json"), "w") as f: json.dump(used + [i], f)
        return r
    return {"text": "I have no rule for that."}


def demo(body):
    said, state["asked"] = last_text(body), state["asked"] + 1
    low = said.lower()
    helper = any(t["function"]["name"] == "finish" for t in body.get("tools", []))
    came_back = body["messages"][-1]["role"] == "tool"
    if "17 plus 25" in said: return {"text": "", "calls": [{"name": "hand_in", "args": {"sum": 42}}]}
    if helper:
        if came_back: return {"text": "", "calls": [{"name": "finish", "args": {"ok": True, "note": "I read the folder. Everything the job asked for is there, and nothing was changed."}}]}
        return {"text": "I'll look at the folder first.", "calls": [{"name": "shell", "args": {"command": "ls -la; sleep 2; echo looked"}}]}
    if came_back: return {"text": "That's done. The details are on your screen.\n\n```\n" + said[-300:] + "\n```\n"}
    if "[jobs]" in low: return {"text": "Your helper is back. It looked through the folder and everything is in place."}
    if "helper" in low: return {"text": "I'll give that to three helpers and tell you when they are back.", "calls": [{"name": "helper", "args": {"job": f"Look through part {n} of the workspace and say what is in it.", "check": "true"}} for n in (1, 2, 3)]}
    if "file" in low or "page" in low: return {"text": "I'll write it now.", "calls": [{"name": "write", "args": {"path": f"hello-{state['asked']}.html", "content": "<!doctype html>\n<title>Hello</title>\n<h1>Hello from Jarvis</h1>\n"}}]}
    if "run" in low or "build" in low: return {"text": "Let me run that.", "calls": [{"name": "shell", "args": {"command": "for i in 1 2 3 4 5; do echo step $i; sleep 1; done"}}]}
    if "which" in low or "choose" in low: return {"text": "", "calls": [{"name": "ask", "args": {"text": "Which colour should the page have?", "options": ["Deep blue", "Warm orange", "Plain white"]}}]}
    return {"text": "Good to hear you. Everything here runs on your own Mac, nothing leaves it. Ask me to write a page, run a build, choose a colour, or send out helpers."}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a): pass

    def answer(self, status, data):
        raw = json.dumps(data).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(raw)
        self.close_connection = True

    def do_GET(self):
        if self.path == "/v1/models": return self.answer(200, {"object": "list", "data": [{"id": state["name"], "object": "model"}]})
        if self.path == "/health": return self.answer(200, {"status": "ok"})
        if self.path == "/v1/memory": return self.answer(200, self.memory())
        self.answer(404, {"error": {"message": "not found"}})

    def memory(self):
        return {"cache_mib": state["cache"], "pending": state["want"] is not None, "footprint_mib": 1750 + state["cache"], "pause_ms": state["pause_ms"], "hold": state["hold"], "still": state["hold"]}

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        if self.path == "/v1/memory":
            d = json.loads(raw)
            if "pause_ms" in d: state["pause_ms"] = max(0, min(5000, int(d["pause_ms"])))
            if "hold" in d: state["hold"] = bool(d["hold"])
            if "cache_mib" in d:
                state["want"] = max(260, min(FULL, int(d["cache_mib"])))
                if one_at_a_time.acquire(blocking=False):
                    apply_memory()
                    one_at_a_time.release()
            return self.answer(200, self.memory())
        if self.path != "/v1/chat/completions": return self.answer(404, {"error": {"message": "not found"}})
        if folder:
            with open(os.path.join(folder, "requests.jsonl"), "ab") as f: f.write(raw + b"\n")
        with one_at_a_time:
            try: self.chat(json.loads(raw))
            except (BrokenPipeError, ConnectionResetError):
                if folder:
                    with open(os.path.join(folder, "cancelled"), "a") as f: f.write("x")

    def piece(self, delta, finish=None):
        self.data(json.dumps({"object": "chat.completion.chunk", "choices": [{"index": 0, "delta": delta, "finish_reason": finish}]}))

    def data(self, text):
        self.wfile.write(f"data: {text}\n\n".encode())
        self.wfile.flush()

    def chat(self, body):
        r = rule_for(body)
        if r.get("mute"):
            time.sleep(r["mute"])
            return
        if "status" in r: return self.answer(r["status"], {"error": {"message": r.get("text", "refused")}})
        end = time.time() + r.get("wait", 0)
        while time.time() < end:
            time.sleep(0.02)
            # A closed connection ends the reading of a prompt.
            self.connection.setblocking(False)
            try:
                if self.connection.recv(1) == b"": raise BrokenPipeError
            except BlockingIOError: pass
            finally: self.connection.setblocking(True)
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True
        self.piece({"role": "assistant"})
        pieces = [{"reasoning_content": r["think"]}] if r.get("think") else []
        pieces += [{"content": w} for w in re.findall(r"\s*\S+\s*?(?=\s|$)|\s+", r.get("text", ""))]
        for i, c in enumerate(r.get("calls", [])):
            args = c["args"] if isinstance(c["args"], str) else json.dumps(c["args"])
            pieces.append({"tool_calls": [{"index": i, "id": f"x{i}", "type": "function", "function": {"name": c["name"], "arguments": ""}}]})
            pieces += [{"tool_calls": [{"index": i, "function": {"arguments": args[k:k + 7]}}]} for k in range(0, len(args), 7)]
        for n, p in enumerate(pieces):
            if n == r.get("die_after"): os._exit(9)
            if n == r.get("error_after"): return self.data(json.dumps({"error": {"message": "out of memory", "type": "server_error"}}))
            while state["hold"]: time.sleep(0.005)
            self.piece(p)
            apply_memory()
            time.sleep(r["slow"] if "slow" in r else 0.0 if folder else speed())
        self.piece({}, "tool_calls" if r.get("calls") else "stop")
        if body.get("stream_options", {}).get("include_usage"):
            self.data(json.dumps({"choices": [], "usage": {"prompt_tokens": len(json.dumps(body["messages"])) // 4, "completion_tokens": len(pieces), "total_tokens": 0}}))
        self.data("[DONE]")


def apply_memory():
    if state["want"] is not None: state["cache"], state["want"] = state["want"], None


def leave(*_):
    """Stores the conversation, as the real one does, and goes."""
    if folder:
        time.sleep(0.1)
        with open(os.path.join(folder, "stored"), "a") as f: f.write("x")
    os._exit(0)


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--port", type=int, default=8080)
    p.add_argument("--dir")
    p.add_argument("--cache-mib", type=int, default=FULL)
    p.add_argument("--alias", default="qwen4-fake")
    p.add_argument("--cache-now-mib", type=int)
    a, _ = p.parse_known_args()
    folder, state["cache"] = a.dir, a.cache_now_mib or a.cache_mib
    state["name"] = a.alias
    signal.signal(signal.SIGTERM, leave)
    signal.signal(signal.SIGINT, leave)
    ThreadingHTTPServer.allow_reuse_address = True
    server = ThreadingHTTPServer(("127.0.0.1", a.port), Handler)
    print("fake engine on", a.port, flush=True)
    server.serve_forever()
