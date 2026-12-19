#!/usr/bin/env python3
"""Times the completions and hovers the index cannot answer by itself.

  fallback_bench.py [<kals>] [--runs N] [--only CASE,...] [--no-live]
                    [--no-item-defaults]

Starts kals (the newest build when none is named) on a fixture project:
smoke.py's loop fixture (a Kairo library, a C++ header with CxxBox, a class
deriving it, a cxx::std::vector, lists, a nested list, a map). Each case
inserts its lines before `return 0`, asks at the cursor, and puts the
buffer back. The server checks the restored text before the next run, so
every ask is the first one at its spot: the index is of the text without
the case's lines, and no earlier answer is reused (a comment unique to the
run keeps the completion memo out).

Prints per case the median over the runs of the wall time from request to
answer, the server's own time (`us` of `$/kals/completed`), how it was
answered, the item count, the bytes of the answer's JSON, and the machine's
one-minute load when the case started: times are comparable only at a
similar load. The client declares `itemDefaults.editRange`, as editors do
(the range is then sent once per list); --no-item-defaults leaves it out.
--no-live starts the server with `liveCheck: false` (a process per ask).
"""

import argparse
import json
import os
import shutil
import statistics
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import smoke
from lsp_client import Client

TAIL = "    return 0\n"
MAIN = smoke.LOOP_MAIN

# (name, kind, lines inserted before `return 0`; the cursor at `|`)
CASES = [
    ("member of an indexed local", "complete", "    vault.|"),
    ("element of an indexed list", "complete", "    pts[0].|"),
    ("loop variable, loop indexed", "complete", None),
    ("loop variable, new loop", "complete", "    for q in pts {\n        q.|\n    }"),
    ("element of a nested list", "complete", "    grid[0][0].|"),
    ("loop over a nested list", "complete", "    for row in grid {\n        for p in row {\n            p.|\n        }\n    }"),
    ("loop variable with a written type", "complete", "    for q: Point in pts {\n        q.|\n    }"),
    ("cxx::std::", "complete", "    cxx::std::|"),
    ("member of a cxx::std::vector<i32>", "complete", "    cv.|"),
    ("member of a C++ class", "complete", "    cb.|"),
    ("class deriving a C++ base", "complete", "    der.|"),
    ("bare name", "complete", "    v|"),
    ("loop variable, new loop, block left open", "complete", "    for q in pts {\n        q.|"),
    ("cxx::std::, block left open", "complete", "    if true {\n        cxx::std::|"),
    ("member of a cxx::std::vector<i32>, block left open", "complete", "    if true {\n        cv.|"),
    ("class deriving a C++ base, block left open", "complete", "    if true {\n        der.|"),
    ("hover: loop variable, new loop", "hover", "    for q in pts {\n        var z = |q.px\n    }"),
    ("hover: field of a nested list element", "hover", "    var z = grid[0][0].|px"),
    ("hover: method of a cxx::std::vector<i32>", "hover", "    var z = cv.|size()"),
    ("hover: member of a class deriving a C++ base", "hover", "    var z = der.|pub_m()"),
]


def text_of(case, run):
    """The buffer of one run and the cursor (line, character) in it."""
    name, kind, lines = case
    if lines is None:
        # Inside the loop the base text holds (and the index has typed).
        text = MAIN.replace("        var u = r.px\n", "        var u = r.px\n        r.|\n", 1)
    else:
        text = MAIN.replace(TAIL, lines + "\n" + TAIL, 1)
    text += "// run %d %s\n" % (run, name)
    k = text.index("|")
    text = text[:k] + text[k + 1:]
    line = text.count("\n", 0, k)
    return text, line, k - (text.rfind("\n", 0, k) + 1)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("kals", nargs="?")
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--only", default="")
    ap.add_argument("--no-live", action="store_true")
    ap.add_argument("--no-item-defaults", action="store_true")
    a = ap.parse_args()
    if a.kals:
        exe = os.path.abspath(a.kals)
    else:
        sys.argv = sys.argv[:1]
        exe = smoke.find_kals()
    cases = [c for c in CASES if not a.only or any(w in c[0] for w in a.only.split(","))]
    base = tempfile.mkdtemp(prefix="kals-fallback-")
    root = os.path.join(base, "proj")
    os.makedirs(os.path.join(root, "src"))
    os.makedirs(os.path.join(root, "inc"))
    open(os.path.join(root, "src", "lib.k"), "w").write(smoke.MEMB_LIB)
    open(os.path.join(root, "src", "main.k"), "w").write(MAIN)
    open(os.path.join(root, "inc", "box.h"), "w").write(smoke.MEMB_HEADER)
    open(os.path.join(root, "kairo_compile.json"), "w").write(
        '{ "version": 1, "entries": [ { "entry": "src/main.k", "args": ["-I", "src", "--cxx-include", "inc"] } ] }\n')
    M = "src/main.k"
    print("kals:", exe)
    print("mode:", "a process per ask" if a.no_live else "live index worker")
    print("load:", " ".join("%.1f" % x for x in os.getloadavg()))
    c = Client(exe, root)
    rows = []
    try:
        caps = {} if a.no_item_defaults else {
            "textDocument": {"completion": {"completionList": {"itemDefaults": ["editRange"]}}}}
        c.start({"liveCheck": not a.no_live}, capabilities=caps)
        c.open(M, MAIN)
        if not c.settle(300):
            sys.exit("the first check did not finish")
        ver = [1]
        for case in cases:
            name, kind = case[0], case[1]
            wall, us, how, count, size = [], [], [], [], []
            load = os.getloadavg()[0]
            for run in range(a.runs):
                text, line, ch = text_of(case, run)
                ver[0] += 1
                c.change(M, ver[0], text)
                start = len(c.notes)
                method = "textDocument/completion" if kind == "complete" else "textDocument/hover"
                t0 = time.time()
                r = c.request(method, c.at(M, line, ch), timeout=600)
                wall.append((time.time() - t0) * 1000)
                size.append(len(json.dumps(r, separators=(",", ":"), ensure_ascii=False).encode()))
                if kind == "complete":
                    c.pump(0.2)
                    done = [n["params"] for n in c.notes[start:] if n["method"] == "$/kals/completed"]
                    d = done[-1] if done else {}
                    us.append(d.get("us", 0) / 1000)
                    how.append(d.get("how", "?"))
                    count.append(len((r or {}).get("items", [])) if isinstance(r, dict) else len(r or []))
                else:
                    v = (r or {}).get("contents", {}).get("value", "") if isinstance(r, dict) else ""
                    how.append("text" if v else "none")
                    count.append(v.count("\n") + 1 if v else 0)
                # Back to the base text, checked: the next run's index is
                # of the text without this case's lines.
                ver[0] += 1
                c.change(M, ver[0], MAIN)
                c.settle(300)
            rows.append((name, statistics.median(wall), statistics.median(us) if us else None,
                         max(set(how), key=how.count), statistics.median(count), statistics.median(size), max(wall), load))
            print("  %-46s done" % name, flush=True)
    finally:
        c.stop()
        shutil.rmtree(base, ignore_errors=True)
    print()
    print("%-46s %9s %9s %9s %6s %7s %9s %6s" % ("case (median of %d runs)" % a.runs, "wall ms", "server ms", "max ms", "how", "items", "bytes", "load"))
    for name, w, s, how, n, b, mx, ld in rows:
        print("%-46s %9.1f %9s %9.1f %6s %7d %9d %6.1f" % (name, w, "-" if s is None else "%.1f" % s, mx, how, n, b, ld))
    print("load:", " ".join("%.1f" % x for x in os.getloadavg()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
