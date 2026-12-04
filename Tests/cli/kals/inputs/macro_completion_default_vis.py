"""Driver for macro_completion_default_vis.k: completion offers another
file's macro only where the compiler expands it. An unmarked top-level
macro has the default of any top-level declaration: `priv` in a file of no
module, so an importer is not offered it; `prot` in a module, so a file of
the same module is. Asked of the compiler's path (index off) and of the
index path.

    python3 macro_completion_default_vis.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

FILES = {
    "base.k": "macro mdv_hidden!() { 1 }\npub macro mdv_pub!() { 2 }\n",
    "mod/module.k": "pub fn mod_entry() -> i32 = 0\n",
    "mod/m.k": "macro mdv_prot!() { 3 }\n",
    "kairo_compile.json": ('{ "version": 1, "entries": [ { "entry": "use.k", "args": [] },'
                           ' { "entry": "mod/sib.k", "args": [] } ] }\n'),
}
USE = ("import self::base::*\n"
       "\n"
       "fn main() -> i32 {\n"
       "    mdv_\n"
       "    return 0\n"
       "}\n")
SIB = ("import self::m::*\n"
       "\n"
       "pub fn sib() -> i32 {\n"
       "    mdv_\n"
       "    return 0\n"
       "}\n")


def ask(c, name, file):
    r = c.request("textDocument/completion", c.at(file, 3, len("    mdv_")), timeout=120)
    c.pump(0.2)
    items = r if isinstance(r, list) else (r or {}).get("items", [])
    got = sorted({i["label"] for i in items if i["label"].startswith("mdv_")})
    print(name, file, "macros:", got)


def session(root, name, index):
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1" if index else "0"})
    c.start(options={"indexCompletion": index})
    c.open("use.k", USE)
    c.open("mod/sib.k", SIB)
    if index:
        print(name, "settled:", "yes" if c.settle() else "no")
    ask(c, name, "use.k")
    ask(c, name, "mod/sib.k")
    print(name, "clean shutdown:", "yes" if c.stop() == 0 else "no")


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-mdv-"))
try:
    os.makedirs(os.path.join(root, "mod"))
    for n, t in FILES.items():
        with open(os.path.join(root, n), "w") as f:
            f.write(t)
    for n, t in (("use.k", USE), ("mod/sib.k", SIB)):
        with open(os.path.join(root, n), "w") as f:
            f.write(t)
    session(root, "run", False)
    session(root, "index", True)
finally:
    shutil.rmtree(root, ignore_errors=True)
