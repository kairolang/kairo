#!/usr/bin/env python3
"""Picks the lit tests a change needs, from Tests/areas.toml and Tests/areas.tsv.

    test_scope.py [--base REV] [--list] [FILE ...]

FILEs, or else the files that differ between REV (default HEAD~1) and the working tree, map to
areas through each area's `sources`. Selected: the tests whose primary area is one of those
areas or a neighbour of one, the tests that list one of those areas as a secondary, every
changed test, and the tests beside a changed fixture. A change in a `broad` area, or to the
lit configuration, can break anything: the answer is the whole suite.

--list prints one path per line for llvm-lit (`Tests` alone for the whole suite);
without it a summary comes first, as comment lines.
"""

import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from check_test_areas import ROOT, load_table, load_tags  # noqa: E402

LIT_CONFIG = ("Tests/lit.cfg.py", "Tests/lit.site.cfg.py")


def submodule_paths():
    out = subprocess.run(["git", "-C", ROOT, "config", "-f", ".gitmodules", "--get-regexp", r"\.path$"],
                         capture_output=True, text=True)
    return [ln.split(None, 1)[1].strip() for ln in out.stdout.splitlines() if " " in ln]


def changed_files(base):
    out = subprocess.run(["git", "-C", ROOT, "diff", "--name-only", base], capture_output=True, text=True)
    if out.returncode != 0:
        sys.exit(f"test_scope: git diff {base} failed: {out.stderr.strip()}")
    # a linked worktree has its submodules as symlinks to the main checkout's, which git reports
    # as changed paths; they are vendored trees, not part of the change
    subs = submodule_paths()
    return [f for f in out.stdout.split() if not any(f == s or f.startswith(s + "/") for s in subs)]


def main():
    args = sys.argv[1:]
    base = "HEAD~1"
    if "--base" in args:
        i = args.index("--base")
        base = args[i + 1]
        del args[i:i + 2]
    as_list = "--list" in args
    files = [a for a in args if a != "--list"] or changed_files(base)

    areas = load_table()
    byid = {a["id"]: a for a in areas}
    rows = load_tags()
    hit, broad, tests, unmapped, why_full = set(), set(), set(), [], []
    for f in files:
        if f.startswith("Tests/"):
            rel = f[len("Tests/"):]
            if f in LIT_CONFIG or os.path.basename(f) == "lit.local.cfg":
                why_full.append(f)
            elif rel in rows:
                tests.add(rel)
            else:
                # a fixture or an input: the tests in its directory read it
                d = os.path.dirname(rel)
                tests |= {t for t in rows if os.path.dirname(t) == d or t.startswith(d + "/")}
            continue
        owners = [a for a in areas if any(r.fullmatch(f) for r in a["_src"])]
        if not owners:
            unmapped.append(f)
        for a in owners:
            hit.add(a["id"])
            if a.get("breadth") == "broad":
                broad.add(a["id"])

    full = bool(broad or why_full)
    selected = hit | {n for a in hit for n in byid[a].get("neighbours", [])}
    if not full:
        # a neighbour selects the tests it is primary for; a hit area also those it is secondary for
        tests |= {t for t, (_, primary, sec) in rows.items() if primary in selected or hit & set(sec)}

    if not as_list:
        print(f"# {len(files)} changed file(s); areas: {', '.join(sorted(hit)) or '-'}")
        if full:
            print(f"# whole suite: broad area(s) {', '.join(sorted(broad)) or '-'}; lit config {', '.join(why_full) or '-'}")
        else:
            print(f"# with neighbours: {len(selected)} area(s), {len(tests)} test(s)")
        if unmapped:
            print(f"# in no area: {', '.join(unmapped)}")
    if full:
        print("Tests")
    else:
        for t in sorted(tests):
            print(f"Tests/{t}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
