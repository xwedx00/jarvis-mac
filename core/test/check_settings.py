#!/usr/bin/env python3
"""Do the four places that know the settings agree? python3 core/test/check_settings.py

TABLE in core/src/settings.blood (what the core reads), core/settings.schema.json (what the page shows), docs/SETTINGS.md
(what explains it) and the code (where it acts). Says everything that is wrong and ends with 1 then.
"""
import json, re, sys
from pathlib import Path

ROOT = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent.parent)
KINDS = {"bool": bool, "int": int, "real": (int, float), "text": str, "choice": str}
NEEDED = {"key": str, "group": str, "title": str, "help": str, "type": str, "live": bool, "restart": bool, "advanced": bool, "doc": str, "where": str, "source": str}
KNOWN = {*NEEDED, "default", "min", "max", "step", "unit", "choices", "better", "worse", "pick"}
NEVER_IN_A_PRESET = {"mode", "workspace"}
wrong = []


def say(what): wrong.append(what)


def fault(e, v):
    """What is wrong with a value, as Rule.fault in settings.blood sees it, or ""."""
    kind = e["type"]
    if isinstance(v, bool) != (kind == "bool") or not isinstance(v, KINDS[kind]): return f"{v!r} is not of the type {kind}"
    if kind in ("int", "real") and not e["min"] <= v <= e["max"]: return f"{v} is outside {e['min']} to {e['max']}"
    if kind == "choice" and v not in [c["value"] for c in e["choices"]]: return f"{v!r} is not one of the choices"
    return ""


def table():
    """The lines of TABLE, and which keys load a model anew (`r.restart = ...` in built_in)."""
    src = (ROOT / "core/src/settings.blood").read_text()
    raw = re.search(r'const TABLE: str = r#"(.*?)"#', src, re.S)
    rule = re.search(r"r\.restart = (.*)", src)
    if not raw or not rule: sys.exit("TABLE or `r.restart =` is not in core/src/settings.blood any more; this check has to learn the new form")
    begins, but = re.findall(r'starts_with\("([^"]+)"\)', rule[1]), re.findall(r'r\.key != "([^"]+)"', rule[1])
    out = {}
    for line in raw[1].splitlines():
        p = [x.strip() for x in line.split(" | ")]
        if len(p) < 4: say(f"table: this line has fewer than four parts: {line}"); continue
        if p[0] in out: say(f"table: {p[0]} is there twice")
        words = [w for w in p[3].split() if w != "|"]
        out[p[0]] = {"type": p[1], "default": json.loads(p[2]), "words": words, "restart": p[0].startswith(tuple(begins)) and p[0] not in but}
    return out


def slug(heading):
    """The anchor of a heading, as `chapter` in screen/pages.js finds it: a dot counts as a dash."""
    return re.sub(r"[\s.]+", "-", re.sub(r"[^\w\s.-]", "", heading.lower()).strip())


def entry(e):
    key = e.get("key", "?")
    for name, kind in NEEDED.items():
        if not isinstance(e.get(name), kind): say(f"schema: {key} has no right `{name}`"); return False
    for name in set(e) - KNOWN: say(f"schema: {key} has a field that nobody knows: {name}")
    if e["type"] not in KINDS: say(f"schema: {key} has the unknown type {e['type']}"); return False
    if "default" not in e: say(f"schema: {key} has no default"); return False
    for name in ("title", "help", "source"):
        if not e[name].strip(): say(f"schema: {key} has an empty `{name}`")
    if e["type"] in ("int", "real"):
        if not all(isinstance(e.get(n), (int, float)) for n in ("min", "max", "step")): say(f"schema: {key} needs min, max and step"); return False
        if not (e["min"] < e["max"] and 0 < e["step"] <= e["max"] - e["min"]): say(f"schema: the range or the step of {key} makes no sense")
    if e["type"] == "choice" and not (isinstance(e.get("choices"), list) and e["choices"] and all(isinstance(c, dict) and c.get("value") and c.get("label") for c in e["choices"])):
        say(f"schema: {key} needs choices with value and label"); return False
    if e["live"] == e["restart"]: say(f"schema: {key} has to be either live or restart")
    if fault(e, e["default"]): say(f"schema: the usual value of {key}: {fault(e, e['default'])}")
    return True


def main():
    try: top = json.loads((ROOT / "core/settings.schema.json").read_text())
    except (OSError, ValueError) as e: sys.exit(f"core/settings.schema.json can't be read: {e}")
    if not isinstance(top, dict) or not isinstance(top.get("settings"), list) or not isinstance(top.get("presets"), list): sys.exit("the schema has to be an object with the lists settings and presets")
    rules = table()
    entries = {}
    for e in top["settings"]:
        if entry(e):
            if e["key"] in entries: say(f"schema: {e['key']} is there twice")
            entries[e["key"]] = e

    doc = (ROOT / "docs/SETTINGS.md").read_text()
    heads = re.findall(r"^#{1,6} (.+)$", doc, re.M)
    anchors = {slug(h) for h in heads}
    if len(anchors) < len(heads): say("docs: two headings have the same anchor")
    sections = {m[1]: m[2] for m in re.finditer(r"^### (\S+)\n(.*?)(?=^##|\Z)", doc, re.M | re.S)}
    open_part = re.search(r"^## Not connected yet\n(.*?)(?=^## |\Z)", doc, re.M | re.S)
    waiting = set(re.findall(r"^- `([a-z_.]+)`", open_part[1], re.M)) if open_part else set()

    # Whoever reads a setting names it, so a key that stands nowhere in the core has no effect.
    code = "\n".join(f.read_text() for f in sorted((ROOT / "core/src").glob("*.blood")) if f.name != "settings.blood" and not f.name.endswith("_tests.blood"))
    used = lambda key: f'"{key}"' in code

    for key, r in rules.items():
        e = entries.get(key)
        if not e:
            if key not in waiting: say(f"{key} is in the core's table, but neither in the schema nor under \"Not connected yet\"")
            elif used(key): say(f"{key} is used by the core now: give it an entry in the schema and a section in the document")
            continue
        for name in ("type", "default", "restart"):
            if e[name] != r[name]: say(f"{key}: `{name}` is {r[name]!r} in the table and {e[name]!r} in the schema")
        if e["type"] in ("int", "real") and [float(w) for w in r["words"]] != [e["min"], e["max"]]: say(f"{key}: the range is {' '.join(r['words'])} in the table and {e['min']} {e['max']} in the schema")
        if e["type"] == "choice" and r["words"] != [c["value"] for c in e["choices"]]: say(f"{key}: the choices are {' '.join(r['words'])} in the table, others in the schema")

    for key, e in entries.items():
        if key not in rules: say(f"{key} is in the schema, but not in the core's table")
        if key in waiting: say(f"{key} is in the schema and under \"Not connected yet\"")
        if not used(key): say(f"{key} is on the page, but nothing in core/src reads it")
        file, _, anchor = e["doc"].partition("#")
        if file != "docs/SETTINGS.md" or anchor != slug(key) or anchor not in anchors: say(f"{key}: there is no {e['doc']}")
        if key not in sections: say(f"docs: there is no section \"### {key}\"")
        elif f"usual `{json.dumps(e['default'])}`" not in sections[key]: say(f"docs: the section of {key} doesn't name the usual value {json.dumps(e['default'])}")
        file, _, symbol = e["where"].partition(": ")
        if not (ROOT / file).is_file(): say(f"{key}: there is no file {file}")
        elif not symbol or symbol not in (ROOT / file).read_text(): say(f"{key}: `{symbol}` is not in {file}")
    for key in sections:
        if key not in entries: say(f"docs: {key} has a section, but no entry in the schema")

    titles = [p.get("title") for p in top["presets"]]
    if len(set(titles)) < len(titles) or not all(titles): say("presets: each one needs a title of its own")
    for p in top["presets"]:
        if not isinstance(p.get("values"), dict): say(f"preset {p.get('title')}: `values` has to be an object"); continue
        for key, v in p["values"].items():
            if key not in entries: say(f"preset {p.get('title')}: there is no setting {key}")
            elif key in NEVER_IN_A_PRESET: say(f"preset {p.get('title')}: {key} doesn't belong into a preset")
            elif fault(entries[key], v): say(f"preset {p.get('title')}: {key}: {fault(entries[key], v)}")

    for w in wrong: print("WRONG ", w)
    print(f"{len(entries)} settings, {len(top['presets'])} presets, {len(waiting)} waiting: " + (f"{len(wrong)} faults" if wrong else "all four places agree"))
    return 1 if wrong else 0


if __name__ == "__main__": sys.exit(main())
