"""Driver for kept_text_new_import.k: an import added, in the buffer, to a file
that invokes another file's macro, then edits its importer has to see.

    python3 kept_text_new_import.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402
from run_count import quiet, runs  # noqa: E402

MAIN = "import shared::scaled\n\nfn main() -> i32 {\n    return scaled(1)\n}\n"
SHARED = "import m::*\n\npub fn scaled(x: i32) -> i32 {\n    return x * three!()\n}\n"
ADDED = "import m::*\nimport extra\n\npub fn scaled(x: i32) -> i32 {\n    return x * three!() + extra::e()\n}\n"
FILES = {"m.k": "pub macro three!() { 3 }\n", "extra.k": "pub fn e() -> i32 {\n    return 1\n}\n",
         "shared.k": SHARED, "main.k": MAIN}

root = os.path.realpath(tempfile.mkdtemp(prefix="kals-new-import-"))
try:
    for name, text in FILES.items():
        with open(os.path.join(root, name), "w") as f:
            f.write(text)
    with open(os.path.join(root, "kairo_compile.json"), "w") as f:
        f.write('{ "version": 1, "entries": [ { "entry": "main.k", "args": ["-I", "."] } ] }\n')
    tmp = os.path.join(root, "tmp")
    os.mkdir(tmp)
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1", "TMPDIR": tmp})
    c.start({"debounceMs": 50})
    for name in ("main.k", "shared.k"):
        before = runs(c)
        c.open(name, FILES[name])
        quiet(c, tmp, before)
    steps = (("import added", ADDED), ("a parameter more", ADDED.replace("x: i32", "x: i32, y: i32")), ("and gone again", ADDED),
             ("a macro call half typed", ADDED.replace("three!()", "three!(1)")), ("and typed", ADDED + "\n"))
    for version, (what, text) in enumerate(steps, 2):
        before, start = runs(c), len(c.notes)
        c.change("shared.k", version, text)
        n = quiet(c, tmp, before)
        whole = sum(m["method"] == "$/kals/analysed" and m["params"].get("mode") == "full" for m in c.notes[start:])
        wrong = [name for name in ("main.k", "shared.k") if c.diagnostics(name)]
        print("%s: whole checks %s, errors in %s" % (what, whole if n.isdigit() else n, ", ".join(wrong) or "none"))
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
