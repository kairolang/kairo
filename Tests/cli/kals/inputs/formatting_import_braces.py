#!/usr/bin/env python3
"""Drives kals formatting of files whose braced imports name a module, or do
not, beside the file, under a project's -I root and by a pin.

usage: formatting_import_braces.py <Analyzer/Dev> <kals> <new directory>
"""
import os, sys

sys.path.insert(0, sys.argv[1])
from lsp_client import Client

root = os.path.abspath(sys.argv[3])

PROJECT = '{ "version": 1, "default_args": ["-I", "lib"], "entries": [\n' \
          '  { "entry": "app/tool.k", "directory": "app", "args": ["-I", "../extra"] } ] }\n'
FILES = {
    "kairo_compile.json": PROJECT,
    "a.k": "pub fn b() -> i32 {\n    return 1\n}\n\npub fn c() -> i32 {\n    return 1\n}\n",
    "a/b.k": "pub fn who() -> i32 {\n    return 2\n}\n",
    "lib/dep.k": "pub fn e() -> i32 {\n    return 1\n}\n",
    "lib/dep/e.k": "pub fn who() -> i32 {\n    return 2\n}\n",
    "extra/far.k": "pub fn g() -> i32 {\n    return 1\n}\n",
    "extra/far/g.k": "pub fn who() -> i32 {\n    return 2\n}\n",
    "pins/x.k": "module a::p\n\npub fn who() -> i32 {\n    return 2\n}\n",
    "main.k": "import a::{b}\n\nfn main()   -> i32 {\n    return b()\n}\n",
    "gone.k": "import a::{c}\n\nfn main() -> i32 {\n    return c()\n}\n",
    "root.k": "import dep::{e}\n\nfn main()   -> i32 {\n    return e()\n}\n",
    "app/tool.k": "import far::{g}\n\nfn main()   -> i32 {\n    return g()\n}\n",
    "pinned.k": "import a::{p}\n\nfn main()   -> i32 {\n    return p()\n}\n",
    "bad.k": "fn main( -> i32 {\n",
}

for rel, text in FILES.items():
    path = os.path.join(root, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)

OPTIONS = {"tabSize": 4, "insertSpaces": True}


def apply(text, edits):
    lines = text.split("\n")
    offset = lambda p: sum(len(l) + 1 for l in lines[:p["line"]]) + p["character"]
    for e in sorted(edits, key=lambda e: offset(e["range"]["start"]), reverse=True):
        text = text[:offset(e["range"]["start"])] + e["newText"] + text[offset(e["range"]["end"]):]
    return text


def first_line(c, rel, method="textDocument/formatting", extra=None):
    text = c.open(rel)
    params = {"textDocument": {"uri": c.uri(rel)}, "options": OPTIONS}
    params.update(extra or {})
    r = c.request(method, params, timeout=120)
    if not isinstance(r, list):
        return "no answer: " + str(r)
    return apply(text, r).split("\n")[0]


kals = os.path.abspath(sys.argv[2])
# The server is started where nothing lies, so that only the files and the
# project say what a module is.
os.makedirs(os.path.join(root, "nothing"), exist_ok=True)
os.chdir(os.path.join(root, "nothing"))
c = Client(kals, root)
c.start()
print("beside the file:", first_line(c, "main.k"))
print("no such module:", first_line(c, "gone.k"))
print("under the project's -I root:", first_line(c, "root.k"))
print("under an entry's -I root:", first_line(c, "app/tool.k"))
print("by a pin:", first_line(c, "pinned.k"))
whole = {"start": {"line": 0, "character": 0}, "end": {"line": 9, "character": 0}}
print("range:", first_line(c, "main.k", "textDocument/rangeFormatting", {"range": whole}))
never = "import a::{b}\n"
uri = "untitled:Untitled-1"
c.notify("textDocument/didOpen", {"textDocument": {"uri": uri, "languageId": "kairo", "version": 1, "text": never}})
r = c.request("textDocument/formatting", {"textDocument": {"uri": uri}, "options": OPTIONS}, timeout=120)
print("never saved:", apply(never, r).split("\n")[0] if isinstance(r, list) else r)
c.open("bad.k")
r = c.request("textDocument/formatting", {"textDocument": {"uri": c.uri("bad.k")}, "options": OPTIONS}, timeout=120)
why = r.get("__error__", {}).get("message", "") if isinstance(r, dict) else ""
print("a refusal:", "did not format" in why, "S047E" in why)
print("it names no scratch file:", "kals-" not in why, "|", why)
c.stop()
