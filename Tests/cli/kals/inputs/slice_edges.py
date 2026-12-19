"""Driver for slice_edges.k: kals answers on text whose slices have no body to take.
A `/**/` block above a declaration is no doc comment, and a document that ends
in a half-typed generic list (`fn <T`, no `>`, no newline) still lists its names
for an import completion.

    python3 slice_edges.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

EMPTY = "/**/\npub fn f() {}\n"
HALF = "pub fn keep() {}\nfn <T"
MAIN = "import half::\nimport empty::f\n"

base = tempfile.mkdtemp(prefix="kals-slice-edges-")
try:
    os.makedirs(os.path.join(base, "src"))
    for name, text in (("empty.k", EMPTY), ("half.k", HALF), ("main.k", MAIN)):
        with open(os.path.join(base, "src", name), "w") as f:
            f.write(text)
    with open(os.path.join(base, "kairo_compile.json"), "w") as f:
        f.write('{ "version": 1, "entries": [ { "entry": "src/main.k", "args": ["-I", "src"] } ] }\n')

    c = Client(sys.argv[2], base)
    c.start()
    c.open("src/empty.k")
    c.open("src/half.k")
    c.open("src/main.k")

    h = c.request("textDocument/hover", c.at("src/empty.k", 1, 8))
    print("hover under an empty block: answered")
    print("hover has a doc paragraph:", "yes" if h and "---" in h.get("contents", {}).get("value", "") else "no")

    r = c.request("textDocument/completion", c.at("src/main.k", 0, 13))
    names = [i["label"] for i in (r or {}).get("items", [])]
    print("import completion lists keep:", "yes" if "keep" in names else "no")
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(base, ignore_errors=True)
