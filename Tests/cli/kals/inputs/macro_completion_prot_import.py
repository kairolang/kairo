"""Driver for macro_completion_prot_import.k: completion offers the macros
an import chain brings only where the compiler expands them. A `prot
import` carries macros to the files of its own module, checked against the
file whose import reached it at each hop, so an outside `pub import` in the
chain does not carry them on; a named macro import brings that one macro.
Asked of the compiler's path (index off) and of the index path.

    python3 macro_completion_prot_import.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

FILES = {
    "lib/module.k": "pub fn lib_entry() -> i32 = 0\n",
    "lib/x.k": ("prot macro mpx!() { 1 }\n"
                "pub macro mpm!() { 2 }\n"
                "pub macro mpq!() { 3 }\n"),
    "lib/a.k": "prot import self::x::*\n",
    "lib/c.k": "prot import self::a::*\n",
    "hub.k": "pub import lib::a::*\n",
}

# file -> its import line; the cursor sits after `mp` on line 3
USERS = {
    "lib/via.k": "import self::a::*",
    "lib/chained.k": "import self::c::*",
    "lib/launder.k": "import hub::*",
    "outside.k": "import lib::a::*",
    "named.k": "import lib::x::mpm!",
}


def text(imp):
    return imp + "\n\npub fn user() -> i32 {\n    mp\n    return 0\n}\n"


def ask(c, name, file):
    r = c.request("textDocument/completion", c.at(file, 3, len("    mp")), timeout=120)
    c.pump(0.2)
    items = r if isinstance(r, list) else (r or {}).get("items", [])
    got = sorted({i["label"] for i in items if i["label"].startswith("mp")})
    print(name, file, "macros:", got)


def session(root, name, index):
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1" if index else "0"})
    c.start(options={"indexCompletion": index})
    for f, imp in USERS.items():
        c.open(f, text(imp))
    if index:
        print(name, "settled:", "yes" if c.settle() else "no")
    for f in USERS:
        ask(c, name, f)
    print(name, "clean shutdown:", "yes" if c.stop() == 0 else "no")


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-mpi-"))
try:
    os.makedirs(os.path.join(root, "lib"))
    entries = ", ".join('{ "entry": "%s", "args": [] }' % f for f in USERS)
    files = dict(FILES)
    files["kairo_compile.json"] = '{ "version": 1, "entries": [ %s ] }\n' % entries
    for f, imp in USERS.items():
        files[f] = text(imp)
    for n, t in files.items():
        with open(os.path.join(root, n), "w") as f:
            f.write(t)
    session(root, "run", False)
    session(root, "index", True)
finally:
    shutil.rmtree(root, ignore_errors=True)
