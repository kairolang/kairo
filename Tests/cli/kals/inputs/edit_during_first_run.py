"""Driver for edit_during_first_run.k: an imported file edited, or closed with an
edit it never saved, during the first check, which KALS_DEBUG_INDEX_DELAY_MS
holds.

    python3 edit_during_first_run.py <Analyzer/Dev> <kals> <KALS_LIVE_CHECK> <edited|closed>
"""
import os
import shutil
import sys
import tempfile
import time

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402
from run_count import going, quiet, runs  # noqa: E402

DEP = "pub fn twice(n: i32) -> i32 {\n    return n * 2\n}\n"
FILES = {"main.k": "import dep::*\n\nfn main() -> i32 {\n    return twice(21) - 42\n}\n", "dep.k": DEP,
         "kairo_compile.json": '{ "version": 1, "entries": [ { "entry": "main.k", "args": ["-I", "."] } ] }\n'}

how = sys.argv[4]
root = os.path.realpath(tempfile.mkdtemp(prefix="kals-first-run-"))
try:
    for name, text in FILES.items():
        with open(os.path.join(root, name), "w") as f:
            f.write(text)
    tmp = os.path.join(root, "tmp")
    os.mkdir(tmp)
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": sys.argv[3], "KALS_DEBUG_INDEX_DELAY_MS": "4000", "TMPDIR": tmp})
    c.start({"debounceMs": 50})
    c.open("dep.k", DEP if how == "edited" else DEP.replace("n: i32", "n: i32, m: i32"))
    c.open("main.k")
    end = time.time() + 60
    while time.time() < end and not going(tmp):
        c.pump(0.05)
    c.pump(0.5)
    if how == "edited":
        c.change("dep.k", 2, DEP.replace("n * 2", "missing_name"))
    else:
        c.notify("textDocument/didClose", {"textDocument": {"uri": c.uri("dep.k")}})
    print(how, "while the first check runs:", "yes" if going(tmp) and not runs(c) else "no")
    n = quiet(c, tmp, 0)
    print("errors: %d in dep.k, %d in main.k" % tuple(len(c.diagnostics(f) or []) for f in ("dep.k", "main.k")))
    print("at rest:", "yes" if n.isdigit() else n)
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
