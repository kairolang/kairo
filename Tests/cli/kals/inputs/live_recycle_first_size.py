"""Driver for live_recycle_first_size.k: a whole check inside a live worker,
at a scripted resident size past the limit of the first check's.

    python3 live_recycle_first_size.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

CORE = """pub fn core() -> i32 {
    return 1
}
"""
EXTRA = """pub fn extra() -> i32 {
    return 2
}
"""


def analysed(c, start):
    return [n["params"] for n in c.notes[start:] if n["method"] == "$/kals/analysed"]


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-first-size-"))
try:
    files = {"core.k": CORE, "extra.k": EXTRA,
             "main.k": "import core::core\n\nfn main() -> i32 {\n    return core()\n}\n",
             "kairo_compile.json": '{ "version": 1, "entries": [ { "entry": "main.k", "args": [] } ] }\n'}
    for name, text in files.items():
        with open(os.path.join(root, name), "w") as f:
            f.write(text)
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1", "KALS_DEBUG_LIVE_RSS_MB": "1000,2100"})
    c.start(options={"debounceMs": 0})
    c.open("core.k")
    c.settle()
    print("first:", analysed(c, 0)[-1].get("mode"))
    start = len(c.notes)
    c.change("core.k", 2, "import extra::extra\n\n" + CORE.replace("return 1", "return extra()"))
    c.settle()
    a = analysed(c, start)[0]
    print("added import: %s (%s)" % (a.get("mode"), a.get("why")))
    # The restarted worker's first check is an answer no edit asked for.
    for _ in range(100):
        if len(analysed(c, start)) > 1:
            break
        c.pump(0.1)
    print("restarted:", "yes" if len(analysed(c, start)) > 1 else "no")
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
