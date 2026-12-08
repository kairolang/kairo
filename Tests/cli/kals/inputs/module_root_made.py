"""Driver for module_root_made.k: a module.k made, then deleted, on disk
between two edits of a file that imports `module::util`.

    python3 module_root_made.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

MAIN = "import module::util\n\nfn main() -> i32 {\n    return util::one() - 1\n}\n"
UTIL = "pub fn one() -> i32 {\n    return 1\n}\n"


def codes(c, rel):
    return [d["code"] for d in c.diagnostics(rel) or []]


def watched(c, rel, kind):
    c.notify("workspace/didChangeWatchedFiles", {"changes": [{"uri": c.uri(rel), "type": kind}]})


base = tempfile.mkdtemp(prefix="kals-module-root-")
try:
    root = os.path.realpath(base)
    os.makedirs(os.path.join(root, "app"))
    for rel, text in (("app/main.k", MAIN), ("app/util.k", UTIL)):
        with open(os.path.join(root, rel), "w") as f:
            f.write(text)
    with open(os.path.join(root, "kairo_compile.json"), "w") as f:
        f.write('{ "version": 1, "entries": [ { "entry": "app/main.k", "args": [] } ] }\n')

    c = Client(sys.argv[2], root)
    c.start({"debounceMs": 50})
    c.open("app/main.k", MAIN)
    c.settle()
    print("no module.k: R069E:", "yes" if "R069E" in codes(c, "app/main.k") else "no")

    with open(os.path.join(root, "app/module.k"), "w") as f:
        f.write("")
    watched(c, "app/module.k", 1)
    c.change("app/main.k", 2, MAIN + "\n")
    c.settle()
    print("module.k made: main.k clean:", "yes" if not codes(c, "app/main.k") else "no " + str(codes(c, "app/main.k")))

    os.remove(os.path.join(root, "app/module.k"))
    watched(c, "app/module.k", 3)
    c.change("app/main.k", 3, MAIN)
    c.settle()
    print("module.k deleted: R069E:", "yes" if "R069E" in codes(c, "app/main.k") else "no")
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(base, ignore_errors=True)
