"""Check local links in repository Markdown and the generated offline guide."""

import re
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlsplit


class Page(HTMLParser):
    def __init__(self, path):
        super().__init__()
        self.anchors = set()
        self.links = []
        self.feed(path.read_text(encoding="utf-8"))
        self.close()

    def handle_starttag(self, tag, attributes):
        for name, value in attributes:
            if name == "id":
                self.anchors.add(value)
            if name in ("href", "src") and value:
                self.links.append(value)


root = Path(__file__).resolve().parents[1]
site = root / ".build/docs"
pages = {path: Page(path) for path in site.rglob("*.html")}
anchors = {path: page.anchors for path, page in pages.items()}
links = {path: page.links for path, page in pages.items()}

for path in [root / "README.md", root / "CHANGELOG.md", *(root / "docs").rglob("*.md")]:
    source = path.read_text(encoding="utf-8")
    links[path] = re.findall(r"\]\(<?([^\s)>]+)>?(?:\s+[\"'][^\n]*?[\"'])?\)", source)
    links[path].extend(re.findall(r"^ {0,3}\[[^\]\n]+\]:\s*<?([^\s>]+)", source, re.MULTILINE))
    headings = re.findall(r"^#{1,6} (.+)$", source, re.MULTILINE)
    anchors[path] = {re.sub(r"[^\w -]", "", heading.lower()).replace(" ", "-") for heading in headings}

errors = []
if site / "index.html" not in pages:
    errors.append("Missing .build/docs/index.html. Build the site first.")
for path, references in links.items():
    directory = site if path in pages else root
    for reference in references:
        url = urlsplit(reference)
        if url.scheme or url.netloc:
            continue
        base = directory if url.path.startswith("/") else path.parent
        target = (base / unquote(url.path).lstrip("/")).resolve() if url.path else path
        missing_anchor = url.fragment and unquote(url.fragment) not in anchors.get(target, set())
        if not target.is_relative_to(directory) or not target.exists() or missing_anchor:
            errors.append(f"{path.relative_to(root)} -> {reference}")

if errors:
    raise SystemExit("\n".join(errors))
print(f"Checked local links and anchors in {len(links)} files.")
