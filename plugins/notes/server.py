"""Notes as an MCP server without any package. Each note is a Markdown file in ~/Jarvis/Notes that the user can read, change
and delete with any program. Python 3.9 or newer, as Apple's command line tools bring it."""
import json
import re
import sys
import time
from pathlib import Path

FOLDER = Path.home() / "Jarvis" / "Notes"
TEXT = {"type": "string"}
TOOLS = [
    {"name": "add", "description": "Writes a note, or adds to the one with this title", "inputSchema": {"type": "object", "properties": {"title": TEXT, "text": TEXT}, "required": ["title", "text"]}},
    {"name": "find", "description": "Finds notes by words; without words the newest", "inputSchema": {"type": "object", "properties": {"words": TEXT}}, "annotations": {"readOnlyHint": True}},
    {"name": "read", "description": "Reads one note", "inputSchema": {"type": "object", "properties": {"title": TEXT}, "required": ["title"]}, "annotations": {"readOnlyHint": True}},
]


def place(title):
    """The file of a note. Nothing of a title can lead out of the folder."""
    name = re.sub(r"[/\\:\x00-\x1f]+", " ", title).strip(" .")[:80]
    if not name:
        raise ValueError("a note needs a title")
    return FOLDER / f"{name}.md"


def all_notes():
    return sorted(FOLDER.glob("*.md"), key=lambda p: p.stat().st_mtime, reverse=True)


def add(title, text):
    path = place(title)
    old = path.exists()
    with path.open("a", encoding="utf-8") as f:
        f.write(f"\n{text}\n" if old else f"# {title.strip()}\n\n{text}\n")
    return f"{'Added to' if old else 'Wrote'} {path}"


def find(words=""):
    wanted = words.lower().split()
    hits = []
    for path in all_notes():
        text = path.read_text(encoding="utf-8", errors="replace")
        whole = f"{path.stem}\n{text}".lower()
        found = sum(w in whole for w in wanted)
        if found or not wanted:
            line = next((l for l in text.splitlines()[1:] if l.strip() and (not wanted or any(w in l.lower() for w in wanted))), "")
            hits.append((found, f"- {path.stem} ({time.strftime('%Y-%m-%d', time.localtime(path.stat().st_mtime))}): {line.strip()[:120]}"))
    # Sorting keeps the order of equal ones: the newest first.
    hits.sort(key=lambda h: -h[0])
    return "\n".join(h[1] for h in hits[:15]) or "There is no such note."


def read(title):
    path = place(title)
    if not path.exists():
        close = [p for p in all_notes() if title.lower() in p.stem.lower()]
        if len(close) != 1:
            raise ValueError("There is no such note. " + find(title))
        path = close[0]
    return path.read_text(encoding="utf-8", errors="replace")


def answer(method, params):
    if method == "initialize":
        return {"protocolVersion": params["protocolVersion"], "capabilities": {"tools": {}}, "serverInfo": {"name": "notes", "version": "0.1.0"}}
    if method == "tools/list":
        return {"tools": TOOLS}
    if method == "tools/call":
        try:
            text, bad = {"add": add, "find": find, "read": read}[params["name"]](**params.get("arguments", {})), False
        except (OSError, ValueError, KeyError, TypeError) as e:
            text, bad = str(e), True
        return {"content": [{"type": "text", "text": text}], "isError": bad}
    return {}


for line in sys.stdin:
    message = json.loads(line)
    if "id" in message:
        print(json.dumps({"jsonrpc": "2.0", "id": message["id"], "result": answer(message["method"], message.get("params", {}))}), flush=True)
