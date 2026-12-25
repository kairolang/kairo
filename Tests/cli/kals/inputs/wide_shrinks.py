"""Driver for wide_shrinks.k: a graph over WIDE_INDEX_LIMIT whose entry drops
most of its imports.

    python3 wide_shrinks.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile
import time

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

LEAVES, KEPT = 100, 3


def entry(leaves):
    return "".join(f"import w{i}::w{i}\n" for i in range(leaves)) + "\nfn main() -> i32 {\n    return w0()\n}\n"


def write(root, name, text):
    with open(os.path.join(root, name), "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def rename(c):
    r = c.request("textDocument/rename", dict(c.at("lib.k", 0, 7), newName="fresh"))
    if "__error__" in r:
        return "refused"
    return f"{sum(len(v) for v in r['changes'].values())} edits in {len(r['changes'])} files"


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-shrinks-"))
try:
    write(root, "lib.k", "pub fn shared(v: i32) -> i32 {\n    return v\n}\n")
    for i in range(LEAVES):
        write(root, f"w{i}.k", f"import lib::shared\n\npub fn w{i}() -> i32 {{\n    return shared({i})\n}}\n")
    write(root, "main.k", entry(LEAVES))
    write(root, "kairo_compile.json", '{ "version": 1, "entries": [ { "entry": "main.k", "args": ["-I", "."] } ] }\n')
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "0"})
    c.start()
    c.open("main.k")
    c.settle()
    c.open("lib.k")
    # Run again over the limit, so the next one is started without a root.
    c.change("main.k", 2, entry(LEAVES) + "// the same\n")
    c.settle()
    print(f"{LEAVES} leaves:", rename(c))
    c.change("main.k", 3, entry(KEPT))
    # The run that finds the graph narrow has the open files' uses alone; one
    # with a root follows it, and a rename answers in full or not at all.
    seen, end = [], time.time() + 60
    while time.time() < end and (not seen or seen[-1] == "refused"):
        r = rename(c)
        if r not in seen:
            seen.append(r)
        c.pump(0.05)
    print(f"{KEPT} leaves:", ", ".join(s for s in seen if s != "refused") or "refused")
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
