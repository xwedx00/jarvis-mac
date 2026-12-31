#!/usr/bin/env python3
"""Measures size and resident memory: measure.py PATH_TO_RELEASE_BINARY. Development only."""
import os, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import e2e
from e2e import Run, call


def resident(pid):
    with open(f"/proc/{pid}/status") as f: return next(int(l.split()[1]) / 1024 for l in f if l.startswith("VmRSS"))


r = Run([{"agent": "main", "when": "many", "calls": [call("helper", job=f"job {n}") for n in range(6)]}, {"agent": "main", "when": "", "text": "Fine, thank you. " + "".join(f"This is thing {n}. " for n in range(8)), "once": False},
         {"agent": "helper", "when": "job", "text": "Working. " * 40, "slow": 0.01, "calls": [call("shell", command="seq 1 20000; sleep 6")], "once": False},
         {"agent": "helper", "when": "", "calls": [call("finish", ok=True, note="n")], "once": False}], {"mode": "auto", "max_agents": 7})
print(f"binary               {os.path.getsize(e2e.JARVIS) / 1e6:6.1f} MB")
time.sleep(2)
print(f"idle after the start {resident(r.proc.pid):6.1f} MB")
for _ in range(10): r.rests(r.say("how are you"))
time.sleep(1)
print(f"after ten answers    {resident(r.proc.pid):6.1f} MB")
r.say("many")
most = 0
end = time.time() + 25
while time.time() < end:
    most = max(most, resident(r.proc.pid))
    jobs = r.ask("GET", "/jobs")[1]["jobs"]
    if len(jobs) == 6 and all(j["state"] == "returned" for j in jobs): break
    time.sleep(0.1)
print(f"most with six agents {most:6.1f} MB")
time.sleep(5)
print(f"idle after them      {resident(r.proc.pid):6.1f} MB")
def used(pid):
    with open(f"/proc/{pid}/stat") as f: p = f.read().rsplit(")", 1)[1].split()
    return (int(p[11]) + int(p[12])) / os.sysconf("SC_CLK_TCK")
a = used(r.proc.pid); time.sleep(10)
print(f"processor when idle  {(used(r.proc.pid) - a) * 10:6.2f} %")
r.close()
