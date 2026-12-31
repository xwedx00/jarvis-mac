#!/usr/bin/env python3
"""How an 8 GB M1 MacBook Pro behaves while Qwen 4 is loaded and tools run. No packages needed.

  python3 bench/mac_sim.py                 every case with every policy
  python3 bench/mac_sim.py --case cargo --policy proposed --trace      one row per second
  python3 bench/mac_sim.py --room          room for tools at each cache size
  python3 bench/mac_sim.py --speed         tokens a second at each cache size, for both exact modes of the engine
  python3 bench/mac_sim.py --check         the rules that must always hold
  python3 bench/mac_sim.py --one-buffer    with the engine's newer exact mode (calculated in engine/docs, never run)
  python3 bench/mac_sim.py --set mac.file_share=0 --set mac.ratio=1.5      try other numbers

It is a calculation, not a Mac. It knows sizes, rates and the thresholds of the macOS kernel, not the order in which
macOS really picks pages. Every number is in cases.json; where it comes from is in docs/LOAD.md.
"""
import argparse, json, os, sys

STEP = 0.25


def line(points, x):
    """A value on a course [[x, y], ...], straight between the points."""
    if x <= points[0][0]:
        return points[0][1]
    for (x0, y0), (x1, y1) in zip(points, points[1:]):
        if x <= x1:
            return y0 + (y1 - y0) * (x - x0) / (x1 - x0) if x1 > x0 else y1
    return points[-1][1]


def reads(engine, cache):
    """MiB of experts read from the SSD for each token, in the middle between the good and the bad estimate."""
    return line([[c[0], (c[3] + c[4]) / 2] for c in engine["curve"]], cache)


def token_ms(engine, cache, disk_free, busy_cores, cores, engine_first):
    """Milliseconds for one token, and the MiB it reads. disk_free: the part of the SSD that is left, 0 to 1."""
    fast = cache >= engine["fast_floor"]
    crowded = max(0.0, min(1.0, busy_cores / cores))
    wait = engine["wait_ms_high_priority"] if engine_first else engine["wait_ms_equal_priority"]
    wakes = engine["wakes_fast"] if fast else engine["wakes_exact"]
    traffic = min(busy_cores, 8) * engine["gb_s_per_busy_core"]
    slower = 1 + engine["memory_ms_share"] * (engine["bandwidth_gb_s"] / (engine["bandwidth_gb_s"] - traffic) - 1)
    mib = reads(engine, cache)
    if fast:  # misses are left out and read for the next token, so the SSD does not hold the token up
        return engine["fast_ms"] * slower + wakes * wait * crowded, mib * engine["fast_reads"]
    disk = engine["random_mib_s"] * max(0.05, disk_free)
    return engine["exact_ms"] * slower + engine["layer_ms"] + wakes * wait * crowded + 1000 * mib / disk, mib


def settle(mac, engine_wired, hot, cold, swap_room):
    """Where the pages are: compressed, swapped, and how much of what is in use does not fit.

    The kernel does not take file pages while they are less than `file_share` (10/27 on macOS, vm_pageout.c) of the
    memory that is not compressed; it compresses anonymous pages instead. `files` is how much file data wants to be
    in memory at all. --set mac.file_share=0 gives the simpler model with a fixed `file_min`."""
    unwired = mac["total"] - mac["wired"] - engine_wired
    r, want, free = mac["ratio"], hot + cold, mac["free_min"]

    def kept(plain):                                 # file pages that stay while `plain` MiB are not compressed
        return min(mac["files"], max(mac["file_min"], mac["file_share"] * plain))

    def fits(k):                                     # anonymous memory that has a place when the compressor holds k
        return unwired - k - kept(unwired - k) - free + r * k

    most = (1 - mac["swap_at"]) * unwired            # the kernel starts to swap when the compressor has taken this much
    if want <= fits(0):
        files = min(mac["files"], unwired - want - free)
        return {"available": unwired - want, "files": files, "compressor": 0.0, "swapped": 0.0, "hot_packed": 0.0, "hot_swapped": 0.0, "lost": 0.0,
                "level": 1, "unwired": unwired, "anon": want}
    lo, hi = 0.0, most
    if want >= fits(most):
        lo = most
    else:
        for _ in range(50):                          # fits() grows with k as long as compressing gains anything
            mid = (lo + hi) / 2
            lo, hi = (mid, hi) if fits(mid) < want else (lo, mid)
    compressor, swapped, lost = lo, 0.0, 0.0
    packed = compressor * r
    if want > fits(most):
        swapped = want - fits(most)
        if swapped / r > swap_room:                  # no space for more swap: the compressor keeps growing, then programs are ended
            lost = swapped - swap_room * r
            swapped = swap_room * r
            compressor = min(unwired * 0.7, compressor + lost / r)
    out = packed + swapped
    hot_out = min(hot, max(0.0, out - cold))
    hot_swapped = min(hot_out, max(0.0, swapped - cold))
    left = (unwired - compressor) / unwired
    level = 4 if left < mac["critical_at"] or hot_swapped > 0 else 2 if left < mac["warn_at"] else 1
    return {"available": free + kept(unwired - compressor), "files": kept(unwired - compressor), "compressor": compressor, "swapped": swapped,
            "hot_packed": hot_out - hot_swapped, "hot_swapped": hot_swapped, "lost": lost, "level": level, "unwired": unwired, "anon": want}


def headroom(mac, seen, at="warn_at"):
    """MiB that programs can still take before macOS warns (at="swap_at": before it swaps). See LOAD.md, "The reading that counts".

    At that point the share `at` of the unwired memory is still uncompressed, the kernel keeps `file_share` of that for files,
    and the compressor and the swap hold `ratio` times their size. The guard cannot know how much file data is in use, so
    it takes the kernel's whole share; with fewer files there is more room than this says."""
    plain = mac[at] * seen["unwired"]
    kept = max(mac["file_min"], mac["file_share"] * plain)
    return plain - kept - mac["free_min"] + mac["ratio"] * (seen["unwired"] - plain + seen["swap"]) - seen["anon"]


def gain(mac, at="warn_at"):
    """MiB of room that one MiB less of wired cache brings."""
    return mac[at] * (1 - mac["file_share"]) + (1 - mac[at]) * mac["ratio"]


class Guard:
    """The policy. Sees only what a program on the Mac could see, and decides; run() carries it out."""

    def __init__(self, rule, data):
        self.rule, self.engine, self.mac = rule, data["engine"], data["mac"]
        self.want = self.engine["full"]
        self.calm_since = self.short_since = None
        self.next_look, self.parked, self.parked_until = 0.0, False, 0.0
        self.held, self.notes, self.trail = [], [], {}
        self.grows, self.grew_at, self.regrets, self.regret_at = 0, -1e9, 0, 0.0

    def say(self, t, text):
        self.notes.append((t, text))

    def look(self, t, seen, tools):
        r, e = self.rule, self.engine
        if "target" not in r or t + 1e-9 < self.next_look:
            return
        self.next_look = t + r["every"]
        if r["reading"] == "available":
            goal, coming = self.want + max(0, seen["available"] - r["files_kept"]) - r["target"], 0
        else:
            coming = sum(max(0, x["peak"] - x["now"]) for x in tools if x.get("peak") and x["state"] in ("runs", "asks"))
            # seen["cache"] is what the engine really holds (its footprint), not the size it was asked for: a cache that
            # is still filling has not taken its memory yet, and counting the size would promise the same room twice
            goal = seen["cache"] + (headroom(self.mac, seen) - r["target"] - coming) / gain(self.mac)
        goal = min(e["full"], max(e["least"], goal))
        if r.get("two_sizes") and goal < e["fast_floor"] * 1.05:
            goal = e["least"]                        # a size in between leaves builds squeezed and buys the model little
        if self.regrets and t - self.regret_at >= r.get("forgive", 300):
            self.regrets, self.regret_at = self.regrets - 1, t
        if goal <= self.want - r["step"] or (goal < self.want and goal == e["least"]):
            if t - self.grew_at < r.get("regret", 0):   # the cache had just grown: wait longer the next time
                self.regrets, self.regret_at, self.grew_at = min(self.regrets + 1, 4), t, -1e9
            self.want, self.calm_since = goal, None
        elif goal >= self.want + r["step"] and (seen["level"] == 1 or r["reading"] == "available"):
            self.calm_since = t if self.calm_since is None else self.calm_since
            if t - self.calm_since >= r["calm"] * 2 ** self.regrets:
                self.want = goal if r.get("two_sizes") else min(goal, self.want + r["up"])
                self.grows, self.grew_at, self.calm_since = self.grows + 1, t, None
        else:
            self.calm_since = None
        if r.get("levers"):
            self.levers(t, seen, tools, coming)

    def leaks(self, t, x):
        """A tool that nobody knows, or that has left what is known of it behind, and that keeps growing."""
        r = self.rule
        trail = self.trail.setdefault(x["name"], [])
        trail.append((t, x["now"]))
        while trail[0][0] < t - r["leak_s"] - 1:
            trail.pop(0)
        if x.get("keep") or x["now"] <= r["leak_mib"] or (x.get("peak") and x["now"] <= r["leak_over"] * x["peak"]):
            return False
        if trail[0][0] > t - r["leak_s"]:
            return False                             # not watched for long enough
        then = [next(m for at, m in trail if at >= t - back) for back in (r["leak_s"], r["leak_s"] * 0.75, r["leak_s"] * 0.5, r["leak_s"] * 0.25)] + [x["now"]]
        # larger in each quarter of the time, also when it grows in jumps; or much larger, in both halves and still now.
        # One jump, as of a link step, is neither.
        return all(b > a + 4 for a, b in zip(then, then[1:])) or (then[4] - then[0] >= r["leak_grow"] and then[2] > then[0] + 4 and then[4] > then[3] + 4)

    def levers(self, t, seen, tools, coming):
        r, e, room = self.rule, self.engine, headroom(self.mac, seen)
        live = [x for x in tools if x["state"] == "runs"]
        for x in live:
            if self.leaks(t, x):
                x["state"] = "held"                  # not ended: one large rustc process looks the same for a while
                self.say(t, "paused " + x["name"] + " and asks")
        live = [x for x in live if x["state"] == "runs"]
        until_swap = headroom(self.mac, seen, "swap_at")
        for x in tools:                              # a known tool starts when its peak fits, at the latest when nothing else runs
            if x["state"] == "asks":
                x.setdefault("asked", t)
                alone = not [y for y in live if not y.get("keep")]
                rest = sum(max(0, y["peak"] - y["now"]) for y in live if y.get("peak"))
                tired = t - x["asked"] >= r["queue_s"]   # nothing waits for ever, also not behind a tool that never ends
                if until_swap - rest >= x["peak"] or (alone and seen["cache"] <= e["least"] + 1) or tired:
                    if tired and until_swap - rest < x["peak"] and not alone:
                        self.say(t, "started " + x["name"] + " after %d s of waiting" % r["queue_s"])
                    x["state"], live = "runs", live + [x]
        # pages that only leave are macOS putting away what nobody uses; an emergency is when they come back as fast
        # and when pages in use are compressed and unpacked again all the time, which the kernel does not call critical
        short = seen["level"] == 4 or (seen["swap_out"] > r["swap_out"] and seen["swap_in"] >= r["swap_in_share"] * seen["swap_out"]) or seen["unpacked"] > r["unpacked"]
        if not short or seen["cache"] > e["least"] + 1:
            self.short_since = None
        elif self.short_since is None:
            self.short_since = t
        elif t - self.short_since >= r["hold_s"]:
            builds = sorted((x for x in live if not x.get("keep")), key=lambda x: x["at"])
            dev = [x for x in live if x.get("dev") and not x.get("used")]
            if dev:                                  # ended, not paused: a paused program keeps its memory
                dev[0]["state"] = "ended"
                self.say(t, "ended " + dev[0]["name"])
            elif len(builds) > 1:
                builds[-1]["state"] = "held"
                self.held.append(builds[-1])
                self.say(t, "paused " + builds[-1]["name"])
            elif not self.parked:
                self.parked, self.parked_until = True, float("inf")
                self.say(t, "parked the engine")
            self.short_since = t
        idle = not [y for y in tools if y["state"] == "runs" and not y.get("keep")]
        if self.held and ((seen["level"] == 1 and room > r["target"]) or idle):   # a paused build must not wait for a calm that never comes
            x = self.held.pop()
            x["state"] = "runs"
            self.say(t, "woke " + x["name"])
        if self.parked and self.parked_until == float("inf") and seen["level"] == 1 and room - coming > (e["base"] + e["least"]) * gain(self.mac) + r["target"]:
            self.parked_until = t + e["return_s"]
            self.say(t, "engine comes back")


def run(data, case, rule, trace=False):
    mac, e = data["mac"], data["engine"]
    tools = []
    for x in case["tools"]:
        x = dict(x)
        if rule.get("few_workers") and x.get("few"):
            x.update(x["few"])
        x.update(state="later", work=0.0, now=0.0, end=x["anon"][-1][0])
        tools.append(x)
    guard, cache = Guard(rule, data), float(e["full"])
    swapped = swap_out = 0.0
    n = {"tokens": 0.0, "read": 0.0, "swap_write": 0.0, "swap_read": 0.0, "slow": 0.0, "bad": 0.0, "fast": 0.0, "parked": 0.0, "refill": 0.0}
    least_speed, worst, killed = 1e9, 1, []
    token_left, t, shift = 0.0, 0.0, 0.0
    while t < case["seconds"]:
        clock = t + shift
        if case.get("sleep") and shift == 0 and t >= case["sleep"]["at"]:
            shift = case["sleep"]["for"]             # nobody works meanwhile; the guard must not take the hour for an hour of calm
            if rule.get("levers"):
                guard.calm_since, guard.next_look = None, 0
            clock = t + shift
        for x in tools:
            if x["state"] == "later" and t >= x["at"]:
                x["state"] = "asks" if rule.get("levers") and x.get("peak") else "runs"
        live = [x for x in tools if x["state"] == "runs"]
        cores = sum(x.get("cores", 0) for x in live)
        share = min(1.0, mac["cores"] / cores) if cores > 0 else 1.0
        hot, cold = mac["apps_hot"] + mac["jarvis_hot"], float(mac["apps_cold"])
        for x in tools:
            if x["state"] in ("runs", "held"):
                x["now"] = line(x["anon"], x["work"])
                part = x["hot"] if x["state"] == "runs" else 0.0
                hot, cold = hot + x["now"] * part, cold + x["now"] * (1 - part)
        if guard.parked and clock >= guard.parked_until:
            guard.parked = False
        parked = guard.parked
        wired = 0 if parked else e["base"] + cache
        s = settle(mac, wired, hot, cold, case.get("free_disk", 60000))
        # pages move: what the state asks for, limited by what the SSD can write, plus the traffic of pages that are in use
        grow = max(0.0, s["swapped"] - swapped)
        moved = min(grow, mac["swap_out_mib_s"] * mac["ratio"] * STEP)
        behind = grow - moved
        swapped = s["swapped"] - behind if grow else s["swapped"]
        drag = drag_of(mac, s) + behind / 500
        faults = s["hot_swapped"] / mac["touch_s"] / drag
        swap_out = moved / mac["ratio"] / STEP + faults / mac["ratio"]
        swap_in = faults / mac["ratio"] * mac["swap_segment_waste"]
        if s["lost"] > 100:                          # no paging space: macOS ends the largest program or asks the person
            big = max((x for x in live if not x.get("keep")), key=lambda x: x["now"], default=None)
            if big and big["now"] > 500:
                big["state"] = "ended"
                killed.append(big["name"])
        other = swap_out + swap_in + sum(x.get("disk", 0) for x in live)
        level = 4 if behind > 200 else s["level"]
        # what the guard will see belongs to this moment, before the engine changes anything
        seen = {"available": s["available"], "unwired": s["unwired"], "anon": s["anon"], "swap": swapped / mac["ratio"], "level": level, "swap_out": swap_out, "swap_in": swap_in, "unpacked": s["hot_packed"] / mac["touch_s"],
                "cache": e["least"] if parked else cache}
        # the engine
        speed = 0.0
        if parked:
            n["parked"] += STEP
        else:
            ms, mib = token_ms(e, cache, 1 - min(0.95, other / mac["disk_mib_s"]), cores, mac["cores"], rule.get("engine_first", False))
            speed = 1000 / ms
            n["tokens"] += speed * STEP
            n["read"] += speed * mib * STEP
            n["fast"] += STEP if cache >= e["fast_floor"] else 0
            least_speed = min(least_speed, speed)
            token_left -= STEP
            if guard.want != cache and token_left <= 0:  # applied between two tokens
                token_left = ms / 1000
                before = cache
                cache = guard.want if guard.want < cache else min(guard.want, cache + e["random_mib_s"] * STEP)
                n["refill"] += max(0.0, cache - before)
        for x in live:
            x["work"] += STEP * share / drag
            if x["work"] >= x["end"] and not x.get("keep"):
                x["state"], x["now"], x["done"] = "done", 0.0, t + STEP
        n["swap_write"] += swap_out * STEP
        n["swap_read"] += swap_in * STEP
        n["slow"] += STEP if drag > 1.25 else 0
        n["bad"] += STEP if drag > 2 else 0
        worst = max(worst, level)
        guard.look(clock, seen, tools)
        if trace and abs(t - round(t)) < 1e-6:
            print("%5.0f s  cache %5.0f  %5.1f tok/s  files %5.0f  compressor %5.0f  swap %5.0f  out %5.0f MiB/s  in %5.0f MiB/s  level %d  drag %.2f  room %5.0f  %s" % (
                t, 0 if parked else cache, speed, s["files"], s["compressor"], swapped, swap_out, swap_in, level, drag, headroom(mac, seen), ", ".join("%s %.0f%s" % (x["name"], x["now"], "" if x["state"] == "runs" else " " + x["state"]) for x in tools if x["state"] in ("runs", "held", "asks"))))
        t += STEP
    work = [x for x in tools if not x.get("keep") and not x.get("leak")]
    late = [(x.get("done", case["seconds"]) - x["at"]) / x["end"] for x in work if x["state"] == "done"]
    hours = case["seconds"] / 3600
    return {"tok_s": n["tokens"] / case["seconds"], "least": 0 if n["parked"] else least_speed, "fast": n["fast"] / case["seconds"],
            "level": worst, "swap_write_h": n["swap_write"] / 1024 / hours, "swap_write": n["swap_write"] / 1024, "read_h": n["read"] / 1024 / hours,
            "slow": n["slow"], "bad": n["bad"], "late": max(late) if late else 0, "open": [x["name"] for x in work if x["state"] not in ("done",)],
            "killed": killed, "notes": guard.notes, "cache_end": cache, "parked": n["parked"], "last": max((x.get("done", 0) for x in work), default=0),
            "grows": guard.grows, "refill": n["refill"] / 1024}


def show(data, cases, rules, trace):
    print("%-13s %-9s %6s %6s %5s %5s %9s %8s %6s %6s %6s %6s %6s  %s" % ("case", "policy", "tok/s", "least", "fast", "level", "swapped", "read", "slow", "thrash", "builds", "ready", "cache", "what happened"))
    print("%-13s %-9s %6s %6s %5s %5s %9s %8s %6s %6s %6s %6s %6s" % ("", "", "mean", "", "%", "worst", "GiB", "GiB/h", "s", "s", "x time", "at s", "grew"))
    for case in cases:
        for name in rules:
            r = run(data, case, data["policies"][name], trace)
            told = "; ".join("%s at %.0f s" % (b, a % 3600) for a, b in r["notes"][:7])
            if r["killed"]:
                told = "macOS ends " + ", ".join(sorted(set(r["killed"]))) + ("; " + told if told else "")
            if r["open"]:
                told += (" | " if told else "") + "not finished: " + ", ".join(r["open"])
            print("%-13s %-9s %6.1f %6.1f %5.0f %5d %9.1f %8.0f %6.0f %6.0f %6.1f %6.0f %6d  %s" % (
                case["name"], name, r["tok_s"], r["least"], 100 * r["fast"], r["level"], r["swap_write"], r["read_h"], r["slow"], r["bad"], r["late"], r["last"], r["grows"], told))


def drag_of(mac, s):
    """How many times slower a tool gets because pages it uses are compressed or on the SSD."""
    return 1 + s["hot_packed"] / mac["touch_s"] / mac["compressor_mib_s"] + s["hot_swapped"] / mac["touch_s"] / mac["swap_in_mib_s"]


def room(data):
    """How much more the tools may take: before anything is compressed, before macOS warns, before it swaps, before it thrashes."""
    mac, e = data["mac"], data["engine"]
    hot, cold = mac["apps_hot"] + mac["jarvis_hot"], mac["apps_cold"]
    rows = [("parked", 0), ("smallest of all (asked 0)", e["base"] + e["absolute_least"]), ("smallest in use (asked 260)", e["base"] + e["least"]),
            ("cache 1,054", e["base"] + 1054), ("cache 1,683", e["base"] + 1683), ("cache 2,300", e["base"] + 2300), ("full, %d" % e["full"], e["base"] + e["full"]),
            ("3,264 as core starts it", e["base"] + 3264), ("3,264 as in the README", 1745 + 3264), ("Dory, small file", 2500), ("Dory, large file", 3300)]
    print("%-28s %10s %12s %14s %12s %15s" % ("loaded", "footprint", "no squeezing", "until warning", "until swap", "thrashing from"))
    for name, wired in rows:
        found = {}
        for tool in range(0, 16000, 10):
            s = settle(mac, wired, hot + 0.85 * tool, cold + 0.15 * tool, 60000)
            for key, true in (("squeeze", s["compressor"] > 0), ("warn", s["level"] > 1), ("swap", s["swapped"] > 0), ("thrash", drag_of(mac, s) > 2)):
                if true:
                    found.setdefault(key, tool)
        print("%-28s %10d %12d %14d %12d %15d" % (name, wired, found["squeeze"], found["warn"], found["swap"], found["thrash"]))


def speed(data):
    mac, e = data["mac"], data["engine"]
    one = dict(e, **e["exact_one_buffer"])
    print("%7s %12s %10s %14s %11s %17s %12s" % ("cache", "MiB/token", "SSD free", "half the SSD", "a quarter", "100% CPU, equal", "one buffer"))
    for c in e["curve"]:
        cells = [token_ms(e, c[0], d, b, mac["cores"], first) for d, b, first in ((1, 0, True), (0.5, 2, True), (0.25, 4, True), (0.9, 5.3, False))]
        cells.append(token_ms(one, c[0], 1, 0, mac["cores"], True))
        part = e["fast_reads"] if c[0] >= e["fast_floor"] else 1
        print("%7d %5.0f to %3.0f " % (c[0], c[3] * part, c[4] * part) + "%10.1f %14.1f %11.1f %17.1f %12.1f" % tuple(1000 / m[0] for m in cells) + ("   fast routing" if c[0] >= e["fast_floor"] else "   exact routing"))


def check(data):
    mac, e, bad = data["mac"], data["engine"], []
    def must(ok, text):
        if not ok:
            bad.append(text)
    s = settle(mac, 0, 1000, 0, 60000)
    must(s["level"] == 1 and s["swapped"] == 0, "an empty Mac must be calm")
    last = -1
    for want in range(0, 20000, 100):                # more demand never means less compression or less swap
        s = settle(mac, e["base"] + e["full"], want * 0.5, want * 0.5, 60000)
        must(s["compressor"] + s["swapped"] >= last - 1e-6, "not monotonous at %d" % want)
        last = s["compressor"] + s["swapped"]
    for a, b in zip(e["curve"], e["curve"][1:]):
        must(reads(e, a[0]) > reads(e, b[0]), "a larger cache must read less")
    for case in data["cases"]:
        r = run(data, case, data["policies"]["proposed"])
        must(r["bad"] <= 5, "%s: %.0f s of thrashing with the proposed levers" % (case["name"], r["bad"]))
        must(not r["killed"], "%s: macOS had to end a program" % case["name"])
        must(not [x for x in r["open"] if "leak" not in x and x not in case.get("never_ends", [])], "%s: %s did not finish" % (case["name"], r["open"]))
        must(r["cache_end"] >= e["fast_floor"] or case.get("stays_small"), "%s: the cache did not come back (%.0f)" % (case["name"], r["cache_end"]))
        must(r["grows"] <= 4, "%s: the cache grew %d times, that is flapping" % (case["name"], r["grows"]))
    for wired in (0, e["base"] + e["least"], e["base"] + e["full"]):  # the guard's arithmetic must find the kernel's own limits
        for want in range(0, 12000, 50):
            s = settle(mac, wired, want * 0.5, want * 0.5, 60000)
            seen = {"unwired": s["unwired"], "anon": s["anon"], "swap": 0.0}
            must((s["level"] > 1) == (headroom(mac, seen) < -1e-6) or abs(headroom(mac, seen)) < 60, "the room until the warning is wrong at %d with %d wired" % (want, wired))
            must((s["swapped"] > 0) == (headroom(mac, seen, "swap_at") < -1e-6) or abs(headroom(mac, seen, "swap_at")) < 60, "the room until swapping is wrong at %d with %d wired" % (want, wired))
    print("\n".join(bad) if bad else "all rules hold")
    return 1 if bad else 0


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--data", default=os.path.join(here, "cases.json"))
    p.add_argument("--case"), p.add_argument("--policy")
    for flag in ("trace", "room", "speed", "check", "one-buffer"):
        p.add_argument("--" + flag, action="store_true")
    p.add_argument("--set", action="append", default=[], metavar="mac.ratio=2.5", help="try another number")
    a = p.parse_args()
    with open(a.data, encoding="utf-8") as f:
        data = json.load(f)
    for item in a.set:
        path, value = item.split("=")
        *way, leaf = path.split(".")
        at = data
        for k in way:
            at = at[k]
        if leaf not in at:
            sys.exit("unknown number: " + path)
        at[leaf] = json.loads(value)
    if a.one_buffer:
        data["engine"].update(data["engine"]["exact_one_buffer"])
    if a.room:
        return room(data)
    if a.speed:
        return speed(data)
    if a.check:
        return check(data)
    cases = [c for c in data["cases"] if not a.case or c["name"] == a.case]
    rules = [a.policy] if a.policy else list(data["policies"])
    if not cases or any(r not in data["policies"] for r in rules):
        sys.exit("cases: %s\npolicies: %s" % (", ".join(c["name"] for c in data["cases"]), ", ".join(data["policies"])))
    show(data, cases, rules, a.trace)


if __name__ == "__main__":
    sys.exit(main())
