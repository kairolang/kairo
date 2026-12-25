"""Driver for held_text_two_entries.k: two entries import a file whose buffer
has a signature the disk's text does not, and then a line that does not parse.

    python3 held_text_two_entries.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile
import time

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

USE = "import shared::scaled\n\nfn main() -> i32 {\n    return scaled(1, 2)\n}\n"
DISK = "pub fn scaled(x: i32) -> i32 {\n    return x\n}\n"
BUFFER = "pub fn scaled(x: i32, y: i32) -> i32 {\n    return x + y\n}\n"
FILES = {"shared.k": DISK, "one.k": USE, "two.k": USE,
         "kairo_compile.json": '{ "version": 1, "entries": [ { "entry": "one.k", "args": ["-I", "."] },'
                               ' { "entry": "two.k", "args": ["-I", "."] } ] }\n'}


def both_checked(since, seconds=30):
    """Waits until the last answer of each entry's worker after note `since`
    leaves no file to re-check."""
    end = time.time() + seconds
    while time.time() < end:
        left = {n["params"]["entry"]: n["params"].get("pending", 0)
                for n in c.notes[since:] if n["method"] == "$/kals/analysed"}
        if len(left) == 2 and not any(left.values()):
            c.barrier()
            return
        c.pump(0.1)
    print("not every entry was checked")


def change(what, version, text):
    since = len(c.notes)
    c.change("shared.k", version, text)
    both_checked(since)
    show(what)


def show(what):
    print("%s: %s" % (what, ", ".join("%s %d" % (n, len(c.diagnostics(n) or [])) for n in ("one.k", "two.k"))))


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-held-"))
try:
    for name, text in FILES.items():
        with open(os.path.join(root, name), "w") as f:
            f.write(text)
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1"})
    c.start({"debounceMs": 50})
    since = len(c.notes)
    for name in ("one.k", "two.k"):
        c.open(name, FILES[name])
    both_checked(since, 120)
    c.open("shared.k", DISK)
    show("the disk's text, errors")
    change("the buffer's, errors", 2, BUFFER)
    change("a line that does not parse, errors", 3, BUFFER + "\nfn broken( {\n")
    change("another, errors", 4, BUFFER + "\nfn broken( {\n\n")
    change("it parses again, errors", 5, BUFFER + "\n")
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
