"""Driver for held_import_made.k: an import that names no file, typed into a file
that invokes another file's macro, and the file then made on disk.

    python3 held_import_made.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile
import time

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402
from run_count import quiet, runs  # noqa: E402

MAIN = "import shared::scaled\n\nfn main() -> i32 {\n    return scaled(1)\n}\n"
SHARED = "import m::*\n\npub fn scaled(x: i32) -> i32 {\n    return x * three!()\n}\n"
ADDED = "import m::*\nimport extra\n\npub fn scaled(x: i32) -> i32 {\n    return x * three!() + extra::e()\n}\n"
FILES = {"m.k": "pub macro three!() { 3 }\n", "shared.k": SHARED, "main.k": MAIN}
EXTRA = "pub fn e() -> i32 {\n    return 1\n}\n"
# Longer than the server waits between two looks at the disk.
QUIET = 8


def put(name, text):
    with open(os.path.join(root, name), "w") as f:
        f.write(text)


def codes(name):
    return sorted({d["code"] for d in c.diagnostics(name) or []})


def full(start):
    return sum(m["method"] == "$/kals/analysed" and m["params"].get("mode") == "full" for m in c.notes[start:])


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-held-import-"))
try:
    for name, text in FILES.items():
        put(name, text)
    put("kairo_compile.json", '{ "version": 1, "entries": [ { "entry": "main.k", "args": ["-I", "."] } ] }\n')
    tmp = os.path.join(root, "tmp")
    os.mkdir(tmp)
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1", "TMPDIR": tmp})
    # The text is sent once this has passed, and not before its syntax pass has
    # said whether to hold it back: that pass has all of it on a loaded machine.
    c.start({"debounceMs": 5000})
    for name in ("main.k", "shared.k"):
        before = runs(c)
        c.open(name, FILES[name])
        quiet(c, tmp, before)
    before, start = runs(c), len(c.notes)
    c.change("shared.k", 2, ADDED)
    quiet(c, tmp, before)
    print("an import of no file: whole checks %d, errors %s" % (full(start), codes("shared.k")))
    before = runs(c)
    put("other.k", EXTRA)
    c.pump(QUIET)
    print("another file made: runs", runs(c) - before)
    start, end = len(c.notes), time.time() + 60
    put("extra.k", EXTRA)
    while (codes("shared.k") or not full(start)) and time.time() < end:
        c.pump(0.1)
    print("its file made: errors %s, in main.k %s" % (codes("shared.k"), codes("main.k")))
    c.pump(QUIET)
    print("whole checks", full(start))
    before = runs(c)
    c.pump(QUIET)
    print("and then: runs", runs(c) - before)
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
