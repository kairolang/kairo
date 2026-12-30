"""Picks the lit tests a change needs, from Tests/areas.toml and Tests/areas.tsv.

    ci.py test-scope [--base REV] [--strict] [--list] [FILE ...]

FILEs, or else the files that differ between the merge base of REV (default HEAD~1) and HEAD and the working
tree, untracked files included, map to
areas through each area's `sources`. Selected: the tests whose primary area is one of those
areas or a neighbour of one, the tests that list one of those areas as a secondary, every
changed test, and the tests that can read a changed fixture (see fixture_tests). A change in a
`broad` area, or to the lit configuration, can break anything: the answer is the whole suite.
A lit.local.cfg selects the tests under its directory.

A file in no area and not in areas.toml's `no_tests` is reported; with --strict (CI) it
selects the whole suite, since nothing says what it can break.

--list prints one path per line for llvm-lit (`Tests` alone for the whole suite);
without it a summary comes first, as comment lines.
"""

import os
import sys
import tomllib

from common import help_if_asked
from check.test_areas import ROOT, TABLE, changed_files, glob_re, load_table, load_tags, owners

LIT_CONFIG = ("Tests/lit.cfg.py", "Tests/lit.site.cfg.py")
# describe the tests, never change what one does
TESTS_META = ("Tests/areas.toml", "Tests/areas.tsv", "Tests/README")


def no_tests():
    with open(TABLE, "rb") as f:
        return [glob_re(g) for g in tomllib.load(f).get("no_tests", [])]


def under(rows, d):
    return {t for t in rows if t.startswith(d + "/")} if d else set(rows)


def fixture_tests(rel, rows):
    """The tests that can read REL, a non-test file under Tests/: every test under the nearest
    directory above it that holds tests (an `inputs/x/` fixture is read from the directory
    around `inputs`), and every test whose text names its last two path components
    (`asm/seven.s`, `../common/x.k`), which catches a fixture read from another directory."""
    d = os.path.dirname(rel)
    got = under(rows, d)
    while not got and d:
        d = os.path.dirname(d)
        got = under(rows, d)
    key = "/".join(rel.split("/")[-2:])
    if "/" in key:
        for t in rows:
            try:
                with open(os.path.join(ROOT, "Tests", t), encoding="utf-8", errors="replace") as f:
                    if key in f.read():
                        got.add(t)
            except OSError:
                pass
    return got


def areas_of(files):
    """The area ids FILES (repository paths) belong to: the areas a file is a source of, and a
    lit test's primary area."""
    areas, rows = load_table(), load_tags()
    out = set()
    for f in files:
        rel = f[len("Tests/"):] if f.startswith("Tests/") else None
        if rel in rows:
            out.add(rows[rel][1])
        else:
            out |= {a["id"] for a in owners(f, areas)}
    return out


def select(files, strict=False):
    """What FILES (repository paths) need: a dict with
        full      True when the whole suite runs
        why_full  the broad areas, lit configuration and (strict) unmapped files behind `full`
        areas     the areas the files are sources of; selected: those and their neighbours
        tests     the selected tests, relative to Tests/ (all of them when full)
        unmapped  files in no area and not in no_tests
        total     the number of lit tests"""
    areas = load_table()
    byid = {a["id"]: a for a in areas}
    rows = load_tags()
    quiet = no_tests()
    hit, broad, tests, unmapped, why_full, fixtures = set(), set(), set(), [], [], []
    for f in files:
        own = owners(f, areas)
        if f.startswith("Tests/"):
            rel = f[len("Tests/"):]
            if rel in rows:
                tests.add(rel)
                continue
            if f in LIT_CONFIG:
                why_full.append(f)
                continue
            if os.path.basename(f) == "lit.local.cfg":
                tests |= under(rows, os.path.dirname(rel))
                continue
            if f in TESTS_META:
                continue
            if not own:
                fixtures.append(rel)
                continue
        elif not own:
            if not any(r.fullmatch(f) for r in quiet):
                unmapped.append(f)
            continue
        for a in own:
            hit.add(a["id"])
            if a.get("breadth") == "broad":
                broad.add(a["id"])
                why_full.append(f"{f} (area {a['id']}, broad)")
    if strict:
        why_full += [f"{f} (in no area)" for f in unmapped]
    full = bool(why_full)
    selected = hit | {n for a in hit for n in byid[a].get("neighbours", [])}
    if full:
        tests = set(rows)
    else:
        # each reads every test: only where the answer counts
        for rel in fixtures:
            tests |= fixture_tests(rel, rows)
        # a neighbour selects the tests it is primary for; a hit area also those it is secondary for
        tests |= {t for t, (_, primary, sec) in rows.items() if primary in selected or hit & set(sec)}
    return {"full": full, "why_full": why_full, "areas": sorted(hit), "selected": sorted(selected),
            "tests": sorted(tests), "unmapped": unmapped, "total": len(rows)}


def main():
    help_if_asked(__doc__)
    args = sys.argv[1:]
    base = "HEAD~1"
    if "--base" in args:
        i = args.index("--base")
        base = args[i + 1]
        del args[i:i + 2]
    flags = {"--list", "--strict"}
    files = [a for a in args if a not in flags] or changed_files(base)
    s = select(files, strict="--strict" in args)

    if "--list" not in args:
        print(f"# {len(files)} changed file(s); areas: {', '.join(s['areas']) or '-'}")
        if s["full"]:
            print(f"# whole suite: {'; '.join(s['why_full'])}")
        else:
            print(f"# with neighbours: {len(s['selected'])} area(s), {len(s['tests'])} test(s)")
        if s["unmapped"]:
            print(f"# in no area: {', '.join(s['unmapped'])}")
    if s["full"]:
        print("Tests")
    else:
        for t in s["tests"]:
            print(f"Tests/{t}")
    return 0
