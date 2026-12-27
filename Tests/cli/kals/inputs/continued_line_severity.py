"""Driver for continued_line_severity.k: the diagnostics of one file, as the
editor gets them.

    python3 continued_line_severity.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

SRC = """fn main() -> i32 {
    var a = 1
        + 2
    var b = a

        + 3
    return b
}
"""

root = os.path.realpath(tempfile.mkdtemp(prefix="kals-continued-"))
try:
    with open(os.path.join(root, "main.k"), "w") as f:
        f.write(SRC)
    c = Client(sys.argv[2], root)
    c.start()
    c.open("main.k", SRC)
    c.settle()
    for d in sorted(c.diagnostics("main.k") or [], key=lambda d: d["range"]["start"]["line"]):
        line = d["range"]["start"]["line"] + 1
        print(f"line {line}: severity {d['severity']}, {d['code']}, {d['message']}")
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
