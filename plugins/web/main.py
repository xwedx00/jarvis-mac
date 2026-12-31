"""Reads a web page as clean text. curl fetches it, because it is on every Mac and knows the Mac's certificates."""
import json
import re
import subprocess
import sys
from html.parser import HTMLParser
from urllib.parse import urljoin

SILENT = {"script", "style", "noscript", "svg", "nav", "footer", "aside", "form", "template", "iframe", "button", "select", "dialog"}
BLOCKS = {"p", "div", "section", "article", "main", "header", "ul", "ol", "table", "tr", "blockquote", "figure", "dl", "dt", "dd", "br", "hr"}
VOID = {"br", "hr", "img", "input", "meta", "link", "source", "wbr", "area", "base", "col", "embed", "track"}


class Page(HTMLParser):
    def __init__(self, base, links):
        super().__init__(convert_charrefs=True)
        self.base, self.links = base, links
        self.out, self.title, self.silent, self.stack, self.to = [], "", 0, [], ""

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag in VOID:
            if tag in ("br", "hr"):
                self.out.append("\n")
            return
        quiet = tag in SILENT or "hidden" in attrs or attrs.get("aria-hidden") == "true"
        self.stack.append((tag, quiet))
        self.silent += quiet
        if self.silent:
            return
        if re.fullmatch("h[1-6]", tag):
            self.out.append("\n\n" + "#" * int(tag[1]) + " ")
        elif tag == "li":
            self.out.append("\n- ")
        elif tag == "pre":
            self.out.append("\n```\n")
        elif tag in ("td", "th"):
            self.out.append(" | ")
        elif tag in BLOCKS:
            self.out.append("\n")
        elif tag == "a":
            self.to = attrs.get("href") or ""

    def handle_endtag(self, tag):
        # Pages forget to close what they opened, so everything above it ends, too.
        if not any(t == tag for t, _ in self.stack):
            return
        while self.stack:
            last, quiet = self.stack.pop()
            self.silent -= quiet
            if last == tag:
                break
        if self.silent:
            return
        if tag == "pre":
            self.out.append("\n```\n")
        elif tag == "a" and self.links and self.to and not self.to.startswith(("#", "javascript:")):
            self.out.append(f" <{urljoin(self.base, self.to)}>")
        elif tag in BLOCKS or re.fullmatch("h[1-6]", tag):
            self.out.append("\n")

    def handle_data(self, data):
        if self.stack and self.stack[-1][0] == "title":
            self.title += data
        elif not self.silent:
            code = any(t == "pre" for t, _ in self.stack)
            self.out.append(data if code else re.sub(r"\s+", " ", data))

    def text(self):
        lines = [l.rstrip() if l.startswith((" ", "\t")) else l.strip() for l in "".join(self.out).split("\n")]
        return re.sub(r"\n{3,}", "\n\n", "\n".join("" if l.strip() in ("", "-", "|") else l for l in lines)).strip()


def fetch(url):
    if not re.match(r"https?://", url):
        url = "https://" + url
    how = ["curl", "-q", "--silent", "--show-error", "--location", "--max-redirs", "5", "--proto", "=http,https", "--compressed", "--max-time", "30", "--max-filesize", "8000000",
           "--user-agent", "Mozilla/5.0 (compatible; Jarvis)", "--write-out", "\n%{http_code} %{url_effective} %{content_type}", "--url", url]
    got = subprocess.run(how, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if got.returncode:
        sys.exit(f"{url}: {got.stderr.decode(errors='replace').strip()}")
    body, _, end = got.stdout.rpartition(b"\n")
    status, at, kind = (end.decode(errors="replace").split(" ", 2) + ["", ""])[:3]
    if not status.startswith("2"):
        sys.exit(f"{at} answered with status {status}")
    charset = re.search(r"charset=([\w-]+)", kind)
    try:
        return body.decode(charset[1] if charset else "utf-8", errors="replace"), at, kind
    except LookupError:
        return body.decode("utf-8", errors="replace"), at, kind


def main():
    given = json.loads(sys.argv[-1])["input"]
    body, url, kind = fetch(given["url"].strip())
    if "html" in kind or body.lstrip()[:15].lower().startswith(("<!doctype html", "<html")):
        page = Page(url, given.get("links", False))
        page.feed(body)
        body, title = page.text(), page.title.strip()
    elif kind.startswith(("text/", "application/json", "application/xml")) or not kind:
        title = ""
    else:
        sys.exit(f"{url} is {kind.split(';')[0]}, not a page to read")
    if given.get("find"):
        words = given["find"].lower().split()
        parts = [p for p in re.split(r"\n\s*\n", body) if any(w in p.lower() for w in words)]
        parts.sort(key=lambda p: -sum(w in p.lower() for w in words))
        body = "\n\n".join(parts[:12]) or "None of these words is on the page."
    print(f"{title or url}\n{url}\n\n{body}")


main()
