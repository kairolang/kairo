"""Driver for atomic_methods.k: completion after an atomic and a pointer to one,
and hover on a call of one of its methods.

    python3 atomic_methods.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

TEXT = """fn count(p: *atomic i64, v: i64) -> i64 {
    var n: atomic i64 = 0
    n.fetch_add(1)
%s
    return n
}

fn main() -> i32 {
    return 0
}
"""
ASKS = [("an atomic", "    n."), ("a pointer to one", "    p->"), ("a plain value", "    v.")]
NAMES = ("fetch_add", "load", "store")

root = os.path.realpath(tempfile.mkdtemp(prefix="kals-atomic-"))
try:
    with open(os.path.join(root, "kairo_compile.json"), "w") as f:
        f.write('{ "version": 1, "entries": [ { "entry": "main.k", "args": [] } ] }\n')
    with open(os.path.join(root, "main.k"), "w") as f:
        f.write(TEXT % "")
    c = Client(sys.argv[2], root)
    c.start()
    c.open("main.k", TEXT % "")
    print("settled:", "yes" if c.settle() else "no")
    for k, (what, line) in enumerate(ASKS):
        c.change("main.k", k + 2, TEXT % line)
        r = c.request("textDocument/completion", c.at("main.k", 3, len(line)), timeout=300)
        labels = {i["label"] for i in ((r if isinstance(r, list) else r["items"]) if r else [])}
        print(what + ":", " ".join(n for n in NAMES if n in labels) or "none")

    c.change("main.k", len(ASKS) + 2, TEXT % "")
    c.settle()
    h = c.request("textDocument/hover", c.at("main.k", 2, 8), timeout=300)
    text = str((h or {}).get("contents", ""))
    print("hover signature:", "yes" if "fetch_add" in text and "MemoryOrder" in text else "no")
    print("hover comment:", "yes" if "returns the value before" in text else "no")
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
