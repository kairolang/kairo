#!/usr/bin/env python3
"""action_pins.py: every action a workflow takes from another repository is named by commit, with the
version behind it, and Dependabot is set to raise the pins. A tag can be moved; a commit cannot."""
import re, sys
from pathlib import Path

github = Path(sys.argv[1]) / ".github"
uses = re.compile(r"^\s*(?:- )?uses:\s*(\S+)(.*)$", re.M)
loose, seen = [], 0
for f in sorted(github.rglob("*.y*ml")):
    for action, rest in uses.findall(f.read_text()):
        if action.startswith("./"):
            continue
        seen += 1
        if not (re.fullmatch(r"[^@]+@[0-9a-f]{40}", action) and re.fullmatch(r"\s+# v\d[\d.]*", rest)):
            loose.append(f"{f.name}: {action}{rest}")
assert seen and not loose, "\n".join(loose)
assert re.search(r"package-ecosystem:\s*github-actions", (github / "dependabot.yml").read_text())
print("actions pinned")
