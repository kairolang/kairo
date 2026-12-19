"""Driver for reexport_completion.k: completion after `hub::` offers what hub
declares and what it re-exports (`pub import`), not what it only imports.
Asked of the compiler's path (index off) and of the index path.

    python3 reexport_completion.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile
from urllib.parse import urlparse
from urllib.request import url2pathname

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

FILES = {
    "lib/module.k": "pub fn lib_entry() -> i32 = 0\n",
    "lib/a.k": "pub fn from_a() -> i32 = 1\n",
    "lib/b.k": "pub fn from_b() -> i32 = 2\npub fn other_b() -> i32 = 3\n",
    "lib/c.k": "pub fn from_c() -> i32 = 4\n",
    "hub.k": ("pub import lib::a::*\n"
              "pub import lib::b::from_b\n"
              "import lib::c::*\n"
              "pub fn hub_own() -> i32 = 5\n"),
}

USE = "import hub\n\npub fn use() -> i32 {\n    return hub::from_a()\n}\n"
USER = "import hub\n\npub fn user() -> i32 {\n    hub::\n    return 0\n}\n"


def rel(uri, root):
    # A file URI's path is /C:/... on Windows; url2pathname makes it a path
    # of that drive, and the answer reads the same on every host.
    path = os.path.realpath(url2pathname(urlparse(uri).path))
    return os.path.relpath(path, os.path.realpath(root)).replace(os.sep, "/")


def names(syms):
    out = []
    for s in syms:
        out.append(s.get("name"))
        out += names(s.get("children") or [])
    return out


def session(root, name, index):
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1" if index else "0"})
    c.start(options={"indexCompletion": index})
    c.open("user.k", USER)
    c.open("use.k", USE)
    c.open("hub.k", FILES["hub.k"])
    if index:
        print(name, "settled:", "yes" if c.settle() else "no")
    r = c.request("textDocument/completion", c.at("user.k", 3, len("    hub::")), timeout=120)
    c.pump(0.2)
    items = r if isinstance(r, list) else (r or {}).get("items", [])
    print(name, "hub:", sorted({i["label"] for i in items}))
    # what hub.k's outline holds and where `hub::from_a` goes: the names a
    # re-export adds to completion must not reach either
    syms = c.request("textDocument/documentSymbol", {"textDocument": {"uri": c.uri("hub.k")}}, timeout=120)
    print(name, "symbols:", sorted(names(syms or [])))
    loc = c.request("textDocument/definition", c.at("use.k", 3, len("    return hub::f")), timeout=120)
    loc = loc[0] if isinstance(loc, list) and loc else loc
    uri = (loc or {}).get("uri") or (loc or {}).get("targetUri") or ""
    rng = (loc or {}).get("range") or (loc or {}).get("targetSelectionRange") or {}
    print(name, "definition:", rel(uri, root) if uri else "none",
          (rng.get("start") or {}).get("line"))
    print(name, "clean shutdown:", "yes" if c.stop() == 0 else "no")


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-reexport-"))
try:
    os.makedirs(os.path.join(root, "lib"))
    files = dict(FILES)
    files["kairo_compile.json"] = ('{ "version": 1, "entries": [ { "entry": "user.k", "args": [] }, '
                                     '{ "entry": "use.k", "args": [] } ] }\n')
    files["user.k"] = USER
    files["use.k"] = USE
    for n, t in files.items():
        with open(os.path.join(root, n), "w") as f:
            f.write(t)
    session(root, "run", False)
    session(root, "index", True)
finally:
    shutil.rmtree(root, ignore_errors=True)
