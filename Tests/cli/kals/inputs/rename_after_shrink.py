"""Driver for rename_after_shrink.k: a rename between the two runs that follow
an edit which brings the graph back under WIDE_INDEX_LIMIT. Each run is held
back (KALS_DEBUG_INDEX_DELAY_MS), so the second is still going when it is asked.

    python3 rename_after_shrink.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile
import time

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402
from run_count import quiet, runs  # noqa: E402

LEAVES = 100  # with them the graph is over the limit
LIB = "pub fn shared(v: i32) -> i32 {\n    return v\n}\n"
USER = "import lib::shared\n\npub fn user() -> i32 {\n    return shared(2)\n}\n"


def main_text(leaves):
    out = "import lib::shared\nimport u::user\n" + "".join("import w%d::w%d\n" % (i, i) for i in range(leaves))
    return out + "\nfn main() -> i32 {\n    return shared(1) + user()\n}\n"


def ask(c, method, **more):
    r = c.request(method, dict(c.at("lib.k", 0, 8), **more), timeout=60)
    if isinstance(r, dict) and "__error__" in r:
        return "refused (%s)" % r["__error__"]["message"]
    if method.endswith("prepareRename"):
        return str(r is not None)
    return ", ".join("%s %d" % (os.path.basename(k), len(v)) 
                     for k, v in sorted((r or {"changes": {}})["changes"].items(), key=lambda e: os.path.basename(e[0])))


def show(c, when):
    print("%s:" % when)
    print("  prepare:", ask(c, "textDocument/prepareRename"))
    print("  rename:", ask(c, "textDocument/rename", newName="fresh"))


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-shrink-"))
try:
    files = {"lib.k": LIB, "u.k": USER, "main.k": main_text(0),
             "kairo_compile.json": '{ "version": 1, "entries": [ { "entry": "main.k", "args": ["-I", "."] } ] }\n'}
    for i in range(LEAVES):
        files["w%d.k" % i] = "pub fn w%d() -> i32 {\n    return %d\n}\n" % (i, i)
    for name, text in files.items():
        with open(os.path.join(root, name), "w") as f:
            f.write(text)
    tmp = os.path.join(root, "tmp")
    os.mkdir(tmp)
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "0", "TMPDIR": tmp, "KALS_DEBUG_INDEX_DELAY_MS": "2500"})
    c.start({"debounceMs": 50})
    c.open("main.k", main_text(0))
    c.open("lib.k", LIB)
    quiet(c, tmp, 0)
    show(c, "under the limit")
    before = runs(c)
    c.change("main.k", 2, main_text(LEAVES))
    quiet(c, tmp, before)
    show(c, "over it")
    before = runs(c)
    c.change("main.k", 3, main_text(0) + "\n")
    end = time.time() + 120
    while runs(c) == before and time.time() < end:
        c.pump(0.05)
    show(c, "back under it, after run %d" % (runs(c) - before))
    print("runs in all:", quiet(c, tmp, before))
    show(c, "after the last")
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
