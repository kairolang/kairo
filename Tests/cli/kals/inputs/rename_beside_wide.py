"""Driver for rename_beside_wide.k: a rename in a small entry beside a wide one
that has an index of a buffer closed since, before and after a file of the wide
one changes on disk.

    python3 rename_beside_wide.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile
import time

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402
from run_count import quiet, runs  # noqa: E402

LEAVES = 100  # over the limit for indexing every file
LIB = "pub fn shared(v: i32) -> i32 {\n    return v\n}\n"
SMALL = "import lib::shared\n\nfn main() -> i32 {\n    return shared(1)\n}\n"
WIDE = "".join("import w%d::w%d\n" % (i, i) for i in range(LEAVES)) + "\nfn main() -> i32 {\n    return w0() + w1()\n}\n"


def put(name, text):
    with open(os.path.join(root, name), "w") as f:
        f.write(text)


def rename():
    r = c.request("textDocument/rename", dict(c.at("small.k", 3, 12), newName="fresh"), timeout=60)
    if "__error__" in r:
        return "refused"
    return ", ".join("%s %d" % (os.path.basename(k), len(v)) for k, v in sorted(r["changes"].items()))


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-beside-"))
try:
    put("lib.k", LIB)
    put("small.k", SMALL)
    put("wide.k", WIDE)
    for i in range(LEAVES):
        put("w%d.k" % i, "pub fn w%d() -> i32 {\n    return %d\n}\n" % (i, i))
    put("kairo_compile.json", '{ "version": 1, "entries": [ { "entry": "small.k", "args": ["-I", "."] }, '
                              '{ "entry": "wide.k", "args": ["-I", "."] } ] }\n')
    tmp = os.path.join(root, "tmp")
    os.mkdir(tmp)
    c = Client(sys.argv[2], root, env={"TMPDIR": tmp})
    c.start({"debounceMs": 50})
    for name in ("small.k", "wide.k"):
        before = runs(c)
        c.open(name)
        quiet(c, tmp, before)
    c.notify("textDocument/didClose", {"textDocument": {"uri": c.uri("wide.k")}})
    c.pump(4)
    print("the wide entry's buffer closed:", rename())
    before = runs(c)
    put("w1.k", "// a line\npub fn w1() -> i32 {\n    return 1\n}\n")
    c.notify("workspace/didChangeWatchedFiles", {"changes": [{"uri": c.uri("w1.k"), "type": 2}]})
    print("a file of its graph changed:", rename())
    quiet(c, tmp, before)
    print("and checked:", rename())
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
