#!/usr/bin/env python3
"""What surrounds the keeper and the models on a Mac, as small stand-ins. The name it is called by says which:

smol-server, llama-server   the two engines: they load, answer, obey and store; llama-server knows no /v1/memory
smol-bench, smol-repack     write a small file where the real ones write theirs
sim_mac.py hub              huggingface.co on a free port, whose number it prints: ranges, broken connections, a login, wrong bytes
sim_mac.py models PROGRAM   tests `PROGRAM models` and `PROGRAM settings` against all that

A file `trouble` in the folder JARVIS_SIM makes an engine end while it starts, as often as the number in it says.
Every engine writes what happens to it into `$JARVIS_SIM/log`.
"""
import hashlib, json, os, random, signal, struct, subprocess, sys, tempfile, threading, time, urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

FOLDER = os.environ.get("JARVIS_SIM", "")


def note(text):
    if FOLDER:
        with open(os.path.join(FOLDER, "log"), "a") as f: f.write(text + "\n")


class Quiet(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a): pass

    def answer(self, status, raw, head={}):
        if not isinstance(raw, bytes): raw = json.dumps(raw).encode()
        self.send_response(status)
        self.send_header("Content-Length", str(len(raw)))
        for k, v in head.items(): self.send_header(k, v)
        self.end_headers()
        self.wfile.write(raw)


def engine(name, args):
    ours = name == "smol-server"
    value = lambda flag: args[args.index(flag) + 1]
    trouble = os.path.join(FOLDER, "trouble")
    left = int(open(trouble).read() or 0) if os.path.exists(trouble) else 0
    note(f"start {name}" + ("" if ours else " " + value("--override-kv")))
    if left:
        with open(trouble, "w") as f: f.write(str(left - 1))
        sys.exit("not enough memory for the graphics chip")
    born, state = time.time(), {"cache_mib": 0, "pause_ms": 0, "hold": False}
    if ours: state["cache_mib"] = int(value("--cache-now-mib" if "--cache-now-mib" in args else "--cache-mib")); time.sleep(0.3)

    def memory():
        """As the real one it obeys only at the next token, which comes after 0.2 s here."""
        done = time.time() - state.get("since", 0) > 0.2
        if done and "want" in state: state["cache_mib"] = state.pop("want")
        return {"cache_mib": state["cache_mib"], "pause_ms": state["pause_ms"], "hold": state["hold"], "still": state["hold"] and done, "pending": "want" in state, "filling": False, "footprint_mib": 1750 + state["cache_mib"]}

    class H(Quiet):
        def do_GET(self):
            if self.path == "/health" and not ours: return self.answer(*((200, {"status": "ok"}) if time.time() - born > 0.4 else (503, {"error": {"message": "Loading model"}})))
            if self.path == "/v1/models": return self.answer(200, {"data": [{"id": value("--alias")}]})
            if self.path == "/v1/memory" and ours: return self.answer(200, memory())
            self.answer(404, {})

        def do_POST(self):
            d = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            if self.path != "/v1/memory" or not ours: return self.answer(404, {})
            note("order " + json.dumps(d, sort_keys=True))
            state["pause_ms"], state["hold"], state["since"] = d["pause_ms"], d["hold"], time.time()
            if "cache_mib" in d: state["want"] = d["cache_mib"]
            self.answer(200, memory())

    def leave(*_):
        note(f"stored {name}")
        os._exit(0)
    signal.signal(signal.SIGTERM, leave)
    ThreadingHTTPServer.allow_reuse_address = True
    ThreadingHTTPServer(("127.0.0.1", int(value("--port"))), H).serve_forever()


# --- GGUF ---

def text(s): return struct.pack("<Q", len(s.encode())) + s.encode()


def gguf(texts, numbers, body=b""):
    out = b"GGUF" + struct.pack("<IQQ", 3, 0, len(texts) + len(numbers) + 1)
    out += text("tokenizer.ggml.tokens") + struct.pack("<IIQ", 9, 8, 2000) + b"".join(text(f"t{i}") for i in range(2000))
    for k, v in texts.items(): out += text(k) + struct.pack("<I", 8) + text(v)
    for k, v in numbers.items(): out += text(k) + struct.pack("<II", 4, v)
    return out + body


def qwen(body=b"", layers=41):
    return gguf({"general.architecture": "qwen4exp", "general.type": "model"}, {"qwen4exp.block_count": layers, "qwen4exp.expert_count": 256, "qwen4exp.embedding_length": 2048}, body)


FAULT = "{%- set args_value = args_value | tojson | safe if args_value is mapping or (args_value is sequence) else args_value | string %}"


def dory(body=b""):
    return gguf({"general.architecture": "dory2", "dory2.layer_pattern": "M-M-M*-M-M-M*-M-M-M*-M-M-M*-M-M-M*-M-M-M-M*-M-M-M-M-", "tokenizer.chat_template": FAULT},
                {"dory2.block_count": 52, "dory2.context_length": 262144, "dory2.attention.head_count": 24, "dory2.attention.head_count_kv": 8, "dory2.attention.key_length": 128, "dory2.input_layer_count": 14, "dory2.recurrent_layer_count": 24}, body)


def hub():
    random.seed(1)
    body, large = random.randbytes(3_000_000), random.randbytes(20_000_000)
    files = {"o/q/m-IQ1_M.gguf": qwen(body), "o/q/m-Q8.gguf": qwen(body[:1000]), "o/q/m-00001-of-00002.gguf": b"GGUF", "o/d/sub dir/dory.gguf": dory(body), "o/bad/x.gguf": qwen(b"1"),
             "o/shape/w.gguf": qwen(large, 60), "o/large/l.gguf": qwen(large), "o/split/a-00001-of-00002.gguf": b"GGUF", "o/none/readme.md": b"x", "o/login/x.gguf": qwen()}
    asked, seen = {}, []

    class H(Quiet):
        def do_GET(self):
            path = urllib.parse.unquote(self.path.split("?")[0]).lstrip("/")
            wants, key = self.headers.get("Range"), self.headers.get("Authorization")
            if path == "seen": return self.answer(200, seen)
            seen.append([path, wants, key])
            parts = path.split("/")
            if path.startswith("api/models/"):
                repo = "/".join(parts[2:4])
                if repo == "o/login" and not key: return self.answer(401, {})
                own = {k[len(repo) + 1:]: v for k, v in files.items() if k.startswith(repo + "/")}
                if not own: return self.answer(404, {})
                return self.answer(200, [{"path": n, "size": len(v), "lfs": {"oid": hashlib.sha256(b"" if repo == "o/bad" else v).hexdigest(), "size": len(v)}} for n, v in own.items()])
            name = "/".join(parts[:2] + parts[4:]) if "resolve" in parts else path
            if name not in files: return self.answer(404, b"")
            whole = files[name]
            first, last = 0, len(whole) - 1
            if wants:
                a, b = wants.split("=")[1].split("-")
                first, last = int(a), min(last, int(b)) if b else last
            if first > last: return self.answer(416, b"")
            self.send_response(206 if wants else 200)
            self.send_header("Content-Length", str(last + 1 - first))
            if wants: self.send_header("Content-Range", f"bytes {first}-{last}/{len(whole)}")
            self.end_headers()
            asked[name] = asked.get(name, 0) + 1
            if 1_000_000 < len(whole) < 5_000_000 and asked[name] <= 2:
                self.wfile.write(whole[first:first + 900_000])
                self.wfile.flush()
                self.connection.shutdown(2)
                self.close_connection = True
                return
            self.wfile.write(whole[first:last + 1])
    server = ThreadingHTTPServer(("127.0.0.1", 0), H)
    server.handle_error = lambda *a: None  # curl hangs up when it has seen enough
    print(server.server_port, flush=True)
    server.serve_forever()


def test_models(program):
    with tempfile.TemporaryDirectory() as top:
        home = os.path.realpath(top) + "/home"
        h = subprocess.Popen([sys.executable, __file__, "hub"], stdout=subprocess.PIPE, text=True)
        try:
            url = f"http://127.0.0.1:{h.stdout.readline().strip()}"
            env = {**os.environ, "JARVIS_HOME": home, "JARVIS_HF": url, "HOME": top}
            env.pop("HF_TOKEN", None), env.pop("HF_HOME", None)
            done = [0]

            def run(code, *args, has="", more={}):
                p = subprocess.run([program, *args], env={**env, **more}, capture_output=True, text=True, timeout=120)
                out = p.stdout + p.stderr
                assert p.returncode == code and has in out, f"{args}: {p.returncode}, wanted {code} and {has!r}\n{out}"
                done[0] += 1
                return out
            load = lambda name: json.load(open(f"{home}/{name}"))
            there = lambda name: os.path.exists(f"{home}/{name}")

            run(0, "models", has="jarvis models add dory")
            run(1, "models", "check", has="no model at all")
            run(0, "models", "prepare", has="nothing to prepare")
            run(0, "models", "add", "o/q", "--as", "big", has="is the large model")
            assert len(run(0, "models", "add", "o/q", "--as", "big").splitlines()) == 1, "the second time is quiet"
            run(0, "models", "add", "o/d:dory.gguf", "--as=small", has="is the small model")
            m = {x["name"]: x for x in load("models.json")["models"]}
            assert m["m-IQ1_M"]["engine"] == "smol" and m["dory"]["engine"] == "llama" and m["dory"]["kv_bytes"] == 24576, m
            assert load("settings.json") == {"model.big": "m-IQ1_M", "model.small": "dory"}
            assert "args_value is boolean or args_value is none or" in open(m["dory"]["args"][1]).read()
            run(1, "models", "add", "o/q:nope.gguf", has="o/q:m-Q8.gguf")
            run(1, "models", "add", "o/split", has="split")
            run(1, "models", "add", "o/none", has="-GGUF")
            run(1, "models", "add", "o/gone", has="I can't find o/gone on Hugging Face")
            run(1, "models", "add", "o/bad", has="damaged")
            assert there("models/x.gguf.bad") and not there("models/x.gguf")
            run(1, "models", "add", "o/shape", has="another size")
            assert not there("models/w.gguf") and not there("models/w.gguf.part")
            run(1, "models", "add", "o/login", has="HF_TOKEN")
            os.makedirs(top + "/user/.cache/huggingface")
            with open(top + "/user/.cache/huggingface/token", "w") as f: f.write("abc\n")
            run(0, "models", "add", "o/login", has="To use it", more={"HOME": top + "/user"})
            run(0, "models", "add", "o/large")
            run(0, "models", "add", url + "/o/q/m-Q8.gguf")
            run(1, "models", "use", "m-Q8", "--as", "small", has="only be the large")
            run(0, "models", "use", "m-Q8", has="is the large model")
            run(0, "models", "check", "--deep")
            own = os.path.realpath(top) + "/mine.gguf"
            with open(own, "wb") as f: f.write(dory(b"mine"))
            run(0, "models", "add", own)
            run(0, "models", "remove", "mine", has="Its file stays")
            assert os.path.exists(own)
            run(0, "models", "remove", "m-Q8", has="deleted")
            assert not there("models/m-Q8.gguf") and "model.big" not in load("settings.json")
            with open(f"{home}/models/dory.gguf", "r+b") as f: f.seek(2_500_000); f.write(b"broken")
            run(0, "models", "check")
            run(1, "models", "check", "--deep", has="damaged")
            os.truncate(f"{home}/models/dory.gguf", 100)
            run(1, "models", "check", has="instead of")
            run(0, "models", "add", "o/d:dory.gguf", has="ready")
            for bad in ("ftp://x", "https://x.org/a.bin", "http://x.org/a.gguf", "./no.gguf", ""): run(1, "models", "add", bad)
            run(2, "models", "dance")
            run(0, "models", "prompt", has="--as big")
            seen = json.loads(subprocess.run(["curl", "-s", url + "/seen"], capture_output=True).stdout)
            assert [s for s in seen if "m-IQ1_M" in s[0]][:3] == [["o/q/resolve/main/m-IQ1_M.gguf", r, None] for r in (None, "bytes=900000-", "bytes=1800000-")], "it goes on where it broke"
            assert [s[1] for s in seen if "w.gguf" in s[0]] == ["bytes=0-16777215"], "of a file that doesn't fit only the front is fetched"
            assert all(s[2] is None or "login" in s[0] for s in seen)
            if os.statvfs(top).f_bavail * os.statvfs(top).f_frsize > 9_200_000_000:
                os.makedirs(f"{home}/bin/engine/bin")
                for t in ("smol-bench", "smol-repack"): os.symlink(os.path.realpath(__file__), f"{home}/bin/engine/bin/{t}")
                run(0, "models", "prepare", has="is ready")
                run(0, "models", "prepare", has="there already")
                assert there("models/m-IQ1_M-hot128.q4pack") and not there("models/m-IQ1_M.calib")

            run(0, "settings", "set", "guard.target_mb", "700", has="= 700")
            run(0, "settings", "get", "guard.target_mb", has="700")
            run(0, "settings", "set", "small.reasoning", "off", has="false")
            run(0, "settings", "set", "guard.while_building", "small", has="small")
            for bad in (("mode", "x"), ("small.loops", "9"), ("voice", "{"), ("max_agents", "1,\"mode\":\"auto\""), ("nope", "1")): run(1, "settings", "set", *bad)
            run(0, "settings", "list", "guard", has="usually 600")
            run(0, "settings", "reset", "guard.target_mb", has="= 600")
            run(2, "settings", "dance")
            assert json.loads(run(0, "settings", "list", "--json"))["small.reasoning"] is False
            print(f"models and settings: {done[0]} calls as expected")
        finally: h.kill()


if __name__ == "__main__":
    name, args = os.path.basename(sys.argv[0]), sys.argv[1:]
    if name in ("smol-server", "llama-server"): engine(name, args)
    elif name in ("smol-bench", "smol-repack"):
        out = args[args.index("--calib-out" if name == "smol-bench" else "--out") + 1]
        with open(out, "w") as f: f.write("made by " + name)
    elif args[:1] == ["hub"]: hub()
    elif len(args) == 2 and args[0] == "models": test_models(os.path.abspath(args[1]))
    else: sys.exit(__doc__)
