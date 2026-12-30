#!/usr/bin/env python3
"""Check the relative links in the Markdown documents.

A link must point to a file in the repository, and an anchor to a heading in
that file. Web addresses are not opened. Standard library only.

  python3 scripts/check-links.py
"""

import re
import subprocess
import sys
import urllib.parse
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FENCE = re.compile(r"^ {0,3}(```|~~~).*?^ {0,3}\1[^\n]*$", re.MULTILINE | re.DOTALL)
CODE = re.compile(r"`[^`\n]+`")
LINK = re.compile(r"\]\(\s*<?([^)\s>]+)>?[^)]*\)")
HTML = re.compile(r"(?:href|src|srcset)=\"([^\"\s]+)")
HEADING = re.compile(r"^ {0,3}#{1,6}\s+(.*?)\s*#*\s*$", re.MULTILINE)


def documents():
    listed = subprocess.run(
        ["git", "-C", str(ROOT), "ls-files", "--cached", "--others",
         "--exclude-standard", "*.md"],
        capture_output=True, text=True, check=True).stdout.splitlines()
    return [ROOT / name for name in sorted(set(listed)) if (ROOT / name).is_file()]


def anchors(path):
    """The anchors that GitHub makes from the headings of a document."""
    seen, result = {}, set()
    for title in HEADING.findall(FENCE.sub("", path.read_text(encoding="utf-8"))):
        title = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", title).replace("`", "")
        slug = re.sub(r"[^\w\- ]", "", title.lower()).replace(" ", "-")
        count = seen.get(slug, 0)
        seen[slug] = count + 1
        result.add(f"{slug}-{count}" if count else slug)
    return result


def problems(path):
    text = CODE.sub("", FENCE.sub("", path.read_text(encoding="utf-8")))
    for target in LINK.findall(text) + HTML.findall(text):
        if re.match(r"[a-z][a-z0-9+.-]*:", target, re.IGNORECASE):
            continue
        name, _, anchor = urllib.parse.unquote(target).partition("#")
        file = (path.parent / name).resolve() if name else path
        if file != ROOT and ROOT not in file.parents:
            yield f"{target} points outside the repository"
        elif not file.exists():
            yield f"{target} does not exist"
        elif anchor and file.suffix == ".md" and anchor not in anchors(file):
            yield f"{target} has no such heading"


def main():
    count = 0
    found = documents()
    for path in found:
        for problem in problems(path):
            print(f"{path.relative_to(ROOT)}: {problem}", file=sys.stderr)
            count += 1
    print(f"{len(found)} documents, {count} broken links")
    return 1 if count else 0


if __name__ == "__main__":
    sys.exit(main())
