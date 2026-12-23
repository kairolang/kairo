"""Driver for kept_text_every_entry.k: two entries import a file whose text
invokes another file's macro, and its signature changes in the buffer.

    python3 kept_text_every_entry.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile
import time

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

USE = "import shared::scaled\n\nfn main() -> i32 {\n    return scaled(1)\n}\n"
SHARED = "import m::*\n\npub fn scaled(x: i32) -> i32 {\n    return x * three!()\n}\n"
FILES = {"m.k": "pub macro three!() { 3 }\n", "shared.k": SHARED, "one.k": USE, "two.k": USE}


def checked(c, name):
    return any(n["method"] == "$/kals/analysed" and os.path.basename(n["params"]["entry"]) == name for n in c.notes)


def wait_for(pred, seconds, c):
    end = time.time() + seconds
    while time.time() < end and not pred():
        c.pump(0.2)
    return "yes" if pred() else "no"


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-kept-"))
try:
    for name, text in FILES.items():
        with open(os.path.join(root, name), "w") as f:
            f.write(text)
    with open(os.path.join(root, "kairo_compile.json"), "w") as f:
        f.write('{ "version": 1, "entries": [ { "entry": "one.k", "args": ["-I", "."] },'
                ' { "entry": "two.k", "args": ["-I", "."] } ] }\n')
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1"})
    c.start({"debounceMs": 50})
    for name in ("one.k", "two.k"):
        c.open(name, USE)
        print("%s checked:" % name, wait_for(lambda: checked(c, name), 120, c))
    c.open("shared.k", SHARED)
    c.pump(2)
    # One change is one request to each entry's worker, sent together.
    c.change("shared.k", 2, SHARED.replace("x: i32", "x: i32, y: i32"))
    for name in ("one.k", "two.k"):
        print("%s has the error of the change:" % name, wait_for(lambda: c.diagnostics(name), 30, c))
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
