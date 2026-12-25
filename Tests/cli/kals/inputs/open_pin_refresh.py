"""Driver for open_pin_refresh.k: what an edit makes the live worker do while a
library's module.k is open with the text the disk has.

    python3 open_pin_refresh.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402
from run_count import quiet, runs  # noqa: E402

PIN = "module geo\n"
MAIN = "import geo::vec\n\nfn main() -> i32 {\n    return vec::one()\n}\n"
FILES = {"lib/module.k": PIN, "lib/vec.k": "pub fn one() -> i32 {\n    return 1\n}\n", "main.k": MAIN,
         "kairo_compile.json": '{ "version": 1, "entries": [ { "entry": "main.k", "args": ["-I", "."] } ] }\n'}


def edit(what, rel, version, text):
    before = runs(c)
    c.change(rel, version, text)
    quiet(c, tmp, before)
    done = [n["params"] for n in c.notes if n["method"] == "$/kals/analysed"][before:]
    print("%s: %s" % (what, ", ".join(p["mode"] for p in done)))


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-pin-"))
try:
    tmp = os.path.join(root, "tmp")
    os.makedirs(tmp)
    os.makedirs(os.path.join(root, "lib"))
    for name, text in FILES.items():
        with open(os.path.join(root, name), "w") as f:
            f.write(text)
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1", "TMPDIR": tmp})
    c.start({"debounceMs": 50})
    c.open("main.k", MAIN)
    quiet(c, tmp, 0)
    edit("module.k closed", "main.k", 2, MAIN + "\n")
    before = runs(c)
    c.open("lib/module.k", PIN)
    quiet(c, tmp, before)
    edit("module.k open", "main.k", 3, MAIN + "\n\n")
    edit("and again", "main.k", 4, MAIN)
    edit("the pin edited", "lib/module.k", 2, PIN + "\n")
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
