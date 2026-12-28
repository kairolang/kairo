#!/usr/bin/env python3
"""Drives cli/kals/wide_graph*.k: runs Analyzer/Dev/live_bench.py on generated
projects and prints what the tests check.

  wide_graph.py <Analyzer/Dev> <kals> <files> [<smaller>]

With <smaller>, instructions per re-checked file of a core edit are compared
with those of a project of that many files.
"""
import contextlib, io, json, os, sys, tempfile

sys.path.insert(0, sys.argv[1])
import live_bench

kals, files = sys.argv[2], int(sys.argv[3])
smaller = int(sys.argv[4]) if len(sys.argv) > 4 else 0


def run(n):
    with tempfile.TemporaryDirectory() as tmp:
        out = os.path.join(tmp, "run.json")
        # 5 s of quiet: longer than the server waits before an idle restart.
        with contextlib.redirect_stdout(io.StringIO()):
            live_bench.main([kals, "--gen", str(n), "--edits", "1", "--quiet", "5", "--json", out])
        return json.load(open(out))


def per_file(r):
    g = r["core"]["instructions_G"]
    return None if g == live_bench.NOT_MEASURED else g["median"] / r["core"]["rechecked"]["median"]


def yes(b):
    return "yes" if b else "no"


r = run(files)
leaf, core = r["leaf"]["rechecked"]["worst"], r["core"]["rechecked"]["worst"]
print("first check settled:", yes(r["first_check"]["settled"]))
print("leaf edit re-checks at most 3 files:", yes(leaf <= 3), f"({leaf:.0f})")
# core/c0.k and all its importers: every file but the other five core files.
print("core edit re-checks its importers and drains:", yes(core == files - 5), f"({core:.0f})")
print("restarts:", r["restarts"]["count"], *r["restarts"]["reasons"])
if smaller:
    a, b = per_file(run(smaller)), per_file(r)
    if a is None or b is None:
        print("instructions per re-checked file:", live_bench.NOT_MEASURED)
    else:
        print("instructions per re-checked file:", "within 10%" if b <= a * 1.1 else "over 10%",
              f"({a * 1000:.0f} M at {smaller}, {b * 1000:.0f} M at {files})")
