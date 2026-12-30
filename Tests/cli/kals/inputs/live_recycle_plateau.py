"""Driver for live_recycle_plateau.k: the idle restart of a live worker, at
scripted resident sizes. A restart shows as a whole check no edit asked for.

    python3 live_recycle_plateau.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

IMPORTERS = 40
CORE = """pub fn base() -> i32 {
    return %d
}
"""


def analysed(c, start):
    return [n["params"] for n in c.notes[start:] if n["method"] == "$/kals/analysed"]


def edit(c, k):
    start = len(c.notes)
    c.change("core.k", k + 1, CORE % (k + 1))
    c.settle()
    a = analysed(c, start)
    print("drain %d: %s, %d files" % (k, a[0].get("mode"), sum(x.get("rechecked", 0) for x in a)))


def pause(c, size, seconds):
    """Pumps through a pause longer than the idle time before a restart."""
    start = len(c.notes)
    for _ in range(int(seconds * 10)):
        if analysed(c, start):
            break
        c.pump(0.1)
    print("pause at %d: %s" % (size, "restarted" if analysed(c, start) else "kept"))


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-plateau-"))
try:
    files = {"core.k": CORE % 1,
             "kairo_compile.json": '{ "version": 1, "entries": [ { "entry": "main.k", "args": [] } ] }\n',
             "main.k": "".join("import use%d::use%d\n" % (i, i) for i in range(IMPORTERS))
                       + "\nfn main() -> i32 {\n    return use0()\n}\n"}
    for i in range(IMPORTERS):
        files["use%d.k" % i] = "import core::base\n\npub fn use%d() -> i32 {\n    return base() + %d\n}\n" % (i, i)
    for name, text in files.items():
        with open(os.path.join(root, name), "w") as f:
            f.write(text)
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1",
                                       "KALS_DEBUG_LIVE_RSS_MB": "1000,1450,1450,1450,1800,1900"})
    c.start(options={"debounceMs": 0})
    c.open("core.k")
    c.settle()
    print("first:", analysed(c, 0)[-1].get("mode"))
    for k in range(1, 5):
        edit(c, k)
    pause(c, 1800, 5.5)
    edit(c, 5)
    pause(c, 1900, 15)
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
