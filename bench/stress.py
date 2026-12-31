#!/usr/bin/env python3
"""Does Jarvis stay alive, and does the Mac stay usable, while everything runs at once? Measures it, on the real machine.

  python3 bench/stress.py                 three Node builds, two dev servers and memory like four browser tabs
  python3 bench/stress.py --rust          also a cargo build with all cores (needs cargo)
  python3 bench/stress.py --real          real Next.js projects instead of stand-ins (needs the network the first time)
  python3 bench/stress.py --seconds 20    shorter phases, to try it out

Jarvis has to be running. Close your own work first if you want clean numbers. Everything it starts is ended again, and
its files stay in ~/.jarvis/stress. The result is printed and written to ~/.jarvis/stress/report.json.
Phases: quiet, builds, after. In each one Jarvis answers one question after another.
"""
import argparse, http.client, json, os, re, shutil, signal, subprocess, sys, tempfile, threading, time, urllib.request
from pathlib import Path

MAC = sys.platform == "darwin"
ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
ap.add_argument("--home", default=str(Path.home() / ".jarvis")); ap.add_argument("--port", type=int, default=4747)
ap.add_argument("--seconds", type=int, default=90); ap.add_argument("--rust", action="store_true"); ap.add_argument("--real", action="store_true")
ap.add_argument("--builds", type=int, default=3); ap.add_argument("--tabs-mb", type=int, default=1600); ap.add_argument("--build-mb", type=int, default=900)
A = ap.parse_args()
HOME = Path(A.home); WORK = HOME / "stress"; WORK.mkdir(parents=True, exist_ok=True)
TOKEN = (HOME / "token").read_text().strip(); BASE = f"http://127.0.0.1:{A.port}"

def call(path, body=None, timeout=10):
    r = urllib.request.Request(BASE + path, data=None if body is None else json.dumps(body).encode(), headers={"X-Jarvis-Token": TOKEN, "Content-Type": "application/json"})
    return json.load(urllib.request.urlopen(r, timeout=timeout))

class Listener(threading.Thread):
    """All events of the core with the time they came."""
    def __init__(self): super().__init__(daemon=True); self.events = []; self.end = threading.Event()
    def run(self):
        while not self.end.is_set():
            try:
                c = http.client.HTTPConnection("127.0.0.1", A.port, timeout=30); c.request("GET", "/events", headers={"X-Jarvis-Token": TOKEN})
                for line in c.getresponse():
                    if line.startswith(b"data:"): self.events.append((time.monotonic(), json.loads(line[5:])))
            except Exception as e: self.why = repr(e); time.sleep(0.3)

class Lag(threading.Thread):
    """How late a program wakes up that only wants to sleep 10 ms: what a person feels as a frozen Mac."""
    CODE = "import time,sys\nwhile 1:\n t=time.monotonic(); time.sleep(.01); d=time.monotonic()-t-.01\n if d>.02: print(time.monotonic(),d,flush=True)"
    def __init__(self): super().__init__(daemon=True); self.late = []; self.p = subprocess.Popen([sys.executable, "-c", self.CODE], stdout=subprocess.PIPE, text=True)
    def run(self):
        for l in self.p.stdout: t, d = l.split(); self.late.append((float(t), float(d)))

def out(*c):
    try: return subprocess.run(c, capture_output=True, text=True, timeout=5).stdout
    except Exception: return ""
def readings():
    """MB available, MB of swap in use, pressure level, pages swapped in and out since the start of the machine."""
    if MAC:
        page = int(out("sysctl", "-n", "hw.pagesize") or 16384); v = {k.strip(): int(n) for k, n in re.findall(r'"?([^":\n]+)"?:\s+(\d+)\.', out("vm_stat"))}
        free = sum(v.get(k, 0) for k in ("Pages free", "Pages inactive", "Pages speculative", "Pages purgeable")) * page >> 20
        used = re.search(r"used = ([\d.]+)M", out("sysctl", "-n", "vm.swapusage")); lvl = int(out("sysctl", "-n", "kern.memorystatus_vm_pressure_level") or 1)
        return dict(free=free, swap=float(used[1]) if used else 0, level=lvl, swapins=v.get("Swapins", 0) * page >> 20, swapouts=v.get("Swapouts", 0) * page >> 20)
    m = {l.split(":")[0]: int(l.split()[1]) >> 10 for l in open("/proc/meminfo")}; s = dict(l.split() for l in open("/proc/vmstat"))
    return dict(free=m["MemAvailable"], swap=m["SwapTotal"] - m["SwapFree"], level=1, swapins=int(s["pswpin"]) >> 8, swapouts=int(s["pswpout"]) >> 8)

class Watch(threading.Thread):
    def __init__(self): super().__init__(daemon=True); self.rows = []; self.end = threading.Event()
    def run(self):
        while not self.end.wait(1): self.rows.append((time.monotonic(), readings()))

# Stand-ins that need no network. They do what builds do: a growing heap, all kinds of small files, bursts on several cores.
BUILD = """const fs=require('fs'),path=require('path'),{Worker,isMainThread,workerData}=require('worker_threads');
const mb=+process.argv[2],dir=process.argv[3];if(isMainThread){fs.mkdirSync(dir,{recursive:true});const keep=[];let i=0;
for(let w=0;w<3;w++)new Worker(__filename,{argv:process.argv.slice(2),workerData:w,resourceLimits:{maxOldGenerationSizeMb:512}});
const t=setInterval(()=>{for(let k=0;k<8;k++){const o={};for(let j=0;j<9000;j++)o['k'+i+'_'+j]='value '+(i*j);keep.push(o)}
fs.writeFileSync(path.join(dir,'chunk-'+(i%400)+'.js'),JSON.stringify(keep[keep.length-1]));i++;
if(process.memoryUsage().rss/1048576>mb){keep.length=keep.length>>1}},5);}
else{let x=0;for(;;){const s=[];for(let i=0;i<2e5;i++)s.push((i*7919)%1e5);s.sort((a,b)=>a-b);x+=JSON.stringify(s).length}}"""
SERVER = "const a=[];for(let i=0;i<60;i++)a.push(Buffer.alloc(3<<20,i));require('http').createServer((q,r)=>r.end('ok')).listen(0);setInterval(()=>a[Math.random()*60|0].fill(1),200)"
TABS = "import time,random,sys\nb=[bytearray(random.randbytes(1<<20)) for _ in range(int(sys.argv[1]))]\nwhile 1:\n for _ in range(40): random.choice(b)[random.randrange(1<<20)]=1\n time.sleep(.05)"

procs = []
def start(cmd, cwd=None, name=""):
    log = open(WORK / f"{name}.log", "w"); p = subprocess.Popen(cmd, cwd=cwd, stdout=log, stderr=log, stdin=subprocess.DEVNULL, start_new_session=True); procs.append((name, p)); return p
def stop_all():
    for _, p in procs:
        if p.poll() is None:
            try: os.killpg(p.pid, signal.SIGTERM)
            except ProcessLookupError: pass
    time.sleep(1)
    for _, p in procs:
        if p.poll() is None:
            try: os.killpg(p.pid, signal.SIGKILL)
            except ProcessLookupError: pass
        p.wait()

def load():
    node = shutil.which("node")
    if not node: print("Node is not installed: only the browser memory is simulated")
    for i in range(A.builds if node else 0):
        if A.real:
            d = WORK / f"next{i}"
            if not d.exists(): subprocess.run(["npx", "-y", "create-next-app@latest", str(d), "--yes"], check=True, stdin=subprocess.DEVNULL)
            start(["sh", "-c", "while :; do rm -rf .next; npx next build; done"], d, f"build{i}")
        else:
            (WORK / "build.js").write_text(BUILD); start([node, str(WORK / "build.js"), str(A.build_mb), str(WORK / f"out{i}")], None, f"build{i}")
    for i in range(2 if node else 0): start([node, "-e", SERVER], None, f"server{i}")
    if A.rust and shutil.which("cargo"):
        d = WORK / "rust"
        if not d.exists():
            subprocess.run(["cargo", "new", "--quiet", str(d)], check=True)
            with open(d / "Cargo.toml", "a") as f: f.write('serde = { version = "1", features = ["derive"] }\nregex = "1"\nsyn = { version = "2", features = ["full"] }\ntokio = { version = "1", features = ["full"] }\nreqwest = "0.12"\n')
        start(["sh", "-c", "while :; do cargo clean -q; cargo build --release; done"], d, "cargo")
    start([sys.executable, "-c", TABS, str(A.tabs_mb)], None, "tabs")

QUESTIONS = ["Say in four sentences how a bicycle gear works.", "Name six rivers and one fact about each.", "Explain in five sentences why bread rises.", "Tell me in eighty words what a lighthouse keeper does."]
def phase(name, L, seconds):
    t0 = time.monotonic(); n = 0; firsts = []
    while time.monotonic() - t0 < seconds:
        asked = time.monotonic(); mark = len(L.events)
        call("/say", {"text": QUESTIONS[n % len(QUESTIONS)]}); n += 1; first = None
        while time.monotonic() - asked < 120:
            new = L.events[mark:]
            if first is None: first = next((t for t, e in new if e.get("type") == "text" and e.get("id") == "main"), None)
            if any(e.get("type") == "agent" and e.get("id") == "main" and e.get("state") in ("done", "failed") for t, e in new): break
            ask = next((e for t, e in new if e.get("type") == "ask"), None)
            if ask: call("/answer", {"ask": ask["id"], "yes": False}); mark = len(L.events)  # nothing may change on the disk here
            time.sleep(0.05)
        firsts.append((first - asked) if first else 120.0)
    return dict(name=name, start=t0, end=time.monotonic(), questions=n, firsts=firsts)

def main():
    sys.stdout.reconfigure(line_buffering=True); signal.signal(signal.SIGTERM, lambda *a: sys.exit(143))
    call("/state"); L = Listener(); L.start(); lag = Lag(); lag.start(); W = Watch(); W.start(); time.sleep(1.5); phases = []
    try:
        print(f"Three phases of about {A.seconds} s"); phases.append(phase("quiet", L, A.seconds)); print("  quiet: done")
        load(); phases.append(phase("builds", L, A.seconds * 2)); dead = [n for n, p in procs if p.poll() is not None]; print("  builds: done")
        stop_all(); phases.append(phase("after", L, A.seconds)); print("  after: done")
    finally: stop_all(); L.end.set(); W.end.set(); lag.p.kill()
    rep = dict(machine=out("sysctl", "-n", "machdep.cpu.brand_string").strip() if MAC else os.uname().machine, phases=[])
    print(f"\n{'':8}{'pieces/s':>9}{'worst 10 s':>11}{'first word':>11}{'longest gap':>12}{'late >0.1 s':>12}{'worst late':>11}{'free MB':>9}{'swap MB in/out':>16}{'level':>6}")
    for p in phases:
        ts = [t for t, e in L.events if p["start"] <= t <= p["end"] and e.get("type") in ("text", "think") and e.get("id") == "main"]
        gaps = [b - a for a, b in zip(ts, ts[1:])]; busy = sum(g for g in gaps if g < 2) or 1
        win = [sum(1 for t in ts if s <= t < s + 10) / 10 for s in range(int(p["start"]), max(int(p["start"]) + 1, int(p["end"]) - 10), 5)]
        rows = [r for t, r in W.rows if p["start"] <= t <= p["end"]] or [readings()]; late = [d for t, d in lag.late if p["start"] <= t <= p["end"]]
        q = dict(name=p["name"], rate=len(ts) / busy, worst_window=min(win) if win else 0, first=sorted(p["firsts"])[len(p["firsts"]) // 2], gap=max(gaps or [0]), late=sum(d > .1 for d in late), worst_late=max(late or [0]),
                 free=min(r["free"] for r in rows), swap_in=rows[-1]["swapins"] - rows[0]["swapins"], swap_out=rows[-1]["swapouts"] - rows[0]["swapouts"], level=max(r["level"] for r in rows), questions=p["questions"])
        rep["phases"].append(q)
        print(f"{q['name']:8}{q['rate']:9.1f}{q['worst_window']:11.1f}{q['first']:10.1f}s{q['gap']:11.1f}s{q['late']:12d}{q['worst_late']:10.2f}s{q['free']:9.0f}{str(q['swap_in'])+'/'+str(q['swap_out']):>16}{q['level']:6d}")
    quiet, builds, after = rep["phases"]
    checks = [("Jarvis answers during the builds, first word within 15 s", builds["first"] <= 15), ("at least 2 pieces a second during the builds", builds["rate"] >= 2),
              ("full speed again afterwards (90 %)", after["rate"] >= .9 * quiet["rate"]), ("the Mac never stands still for more than 0.5 s", builds["worst_late"] <= .5),
              ("no build was killed", not [n for n in dead if n.startswith(("build", "cargo"))])]
    rep["checks"] = [dict(what=w, ok=ok) for w, ok in checks]; print()
    for w, ok in checks: print("  ok   " if ok else "  FAIL ", w)
    (WORK / "report.json").write_text(json.dumps(rep, indent=1)); print(f"\n{WORK / 'report.json'}"); return 0 if all(ok for _, ok in checks) else 1
if __name__ == "__main__": sys.exit(main())
