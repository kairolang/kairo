"""Driver for wide_rename.k: rename on a graph over WIDE_INDEX_LIMIT, whose
index has rows for the open buffers only, and on a project with an entry that
has no index.

    python3 wide_rename.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

LIB = """pub fn shared(v: i32) -> i32 {
    var total = v + hidden(v)
    return total
}

priv fn hidden(amount: i32) -> i32 {
    return amount
}
"""


def write(root, name, text):
    with open(os.path.join(root, name), "w") as f:
        f.write(text)


def project(root, leaves):
    write(root, "lib.k", LIB)
    for i in range(leaves):
        write(root, "w%d.k" % i, "import lib::shared\n\npub fn w%d() -> i32 {\n    return shared(%d)\n}\n" % (i, i))
    main = "".join("import w%d::w%d\n" % (i, i) for i in range(leaves))
    write(root, "main.k", main + "\nfn main() -> i32 {\n    return w0()\n}\n")
    write(root, "small.k", "import lib::shared\n\nfn main() -> i32 {\n    return shared(1)\n}\n")
    write(root, "kairo_compile.json",
          '{ "version": 1, "entries": [ { "entry": "main.k", "args": ["-I", "."] },'
          ' { "entry": "small.k", "args": ["-I", "."] } ] }\n')


def two_entries(root):
    write(root, "lib.k", LIB)
    for name in ("one.k", "two.k"):
        write(root, name, "import lib::shared\n\nfn main() -> i32 {\n    return shared(1)\n}\n")
    write(root, "kairo_compile.json",
          '{ "version": 1, "entries": [ { "entry": "one.k", "args": ["-I", "."] },'
          ' { "entry": "two.k", "args": ["-I", "."] } ] }\n')


def open_file(c, root, name):
    with open(os.path.join(root, name)) as f:
        c.open(name, f.read())
    c.settle()


def renamed(c, root, needle):
    before = LIB[:LIB.index(needle)]
    at = c.at("lib.k", before.count("\n"), len(before) - (before.rfind("\n") + 1))
    p = c.request("textDocument/prepareRename", at)
    r = c.request("textDocument/rename", dict(at, newName="fresh"))

    def reason(x):
        # kals writes "/" in a path on every host
        return x["__error__"]["message"].replace(root.replace(os.sep, "/") + "/", "")

    ok = "refused (%s)" % reason(p) if p and "__error__" in p else str(p is not None)
    if "__error__" in r:
        return "prepare %s, rename refused (%s)" % (ok, reason(r))
    edits = r["changes"]
    return "prepare %s, %d edits in %d files" % (ok, sum(len(v) for v in edits.values()), len(edits))


for live in ("0", "1"):
    for leaves in (3, 100):
        root = os.path.realpath(tempfile.mkdtemp(prefix="kals-wide-"))
        try:
            project(root, leaves)
            c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": live})
            c.start()
            # lib.k is answered by the first entry; small.k by its own. Each open
            # starts an analysis (an open that starts none would not settle).
            for name in ("lib.k", "small.k"):
                open_file(c, root, name)
            print("%s, %d leaves" % ("live" if live == "1" else "runs", leaves))
            for what, needle in (("public function", "shared"), ("local", "total"),
                                 ("private function", "hidden(v)"), ("its parameter", "amount:")):
                print("  %s: %s" % (what, renamed(c, root, needle)))
            print("clean shutdown:", "yes" if c.stop() == 0 else "no")
        finally:
            shutil.rmtree(root, ignore_errors=True)

    root = os.path.realpath(tempfile.mkdtemp(prefix="kals-wide-"))
    try:
        two_entries(root)
        c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": live})
        c.start()
        open_file(c, root, "lib.k")
        print("%s, two entries" % ("live" if live == "1" else "runs"))
        print("  public function: %s" % renamed(c, root, "shared"))
        print("  local: %s" % renamed(c, root, "total"))
        open_file(c, root, "two.k")
        print("  two.k opened: %s" % renamed(c, root, "shared"))
        print("clean shutdown:", "yes" if c.stop() == 0 else "no")
    finally:
        shutil.rmtree(root, ignore_errors=True)
