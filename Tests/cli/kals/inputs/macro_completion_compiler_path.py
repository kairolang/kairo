"""Driver for macro_completion_compiler_path.k: a bare-name completion that
the compiler answers (a process of its own, or a live worker's copy) offers
the macros the index path does: the file's own, those a macro import brings
in through what it re-exports, and the builtin ones; not a `priv` macro of
the imported file, nor one of a file it does not import (both R013E). The
index path is turned off, so the compiler answers every completion.

    python3 macro_completion_compiler_path.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

FILES = {
    "base.k": "pub macro mre_deep!() { 1 }\npriv macro mre_hidden!() { 2 }\n",
    "wild.k": "pub import self::base::*\n",
    "far.k": "pub macro mre_far!() { 4 }\n",
    # an entry of a project: the live worker answers no ad hoc entry
    "kairo_compile.json": '{ "version": 1, "entries": [ { "entry": "use.k", "args": [] } ] }\n',
}
USE = ("import self::wild::*\n"
       "\n"
       "macro mre_own!() { 3 }\n"
       "\n"
       "fn main() -> i32 {\n"
       "    mre_\n"
       "    return 0\n"
       "}\n")


def ask(c, name, want_how, line=5, col=len("    mre_")):
    start = len(c.notes)
    r = c.request("textDocument/completion", c.at("use.k", line, col), timeout=120)
    c.pump(0.2)
    items = r if isinstance(r, list) else (r or {}).get("items", [])
    got = {i["label"] for i in items}
    how = [n["params"].get("how") for n in c.notes[start:] if n["method"] == "$/kals/completed"]
    print(name, "answered by the compiler:", "yes" if how and how[-1] in want_how else how)
    print(name, "macros:", sorted(x for x in got if x.startswith("mre_")))
    print(name, "builtin macro:", "yes" if "stringify!" in got else "no")
    return next((i for i in items if i["label"] == "mre_own!"), {})


def inserts(own):
    return own.get("textEdit", {}).get("newText", own.get("insertText", ""))


def run(root):
    # A process: asked right after didOpen, before the first analysis.
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "0"})
    c.start(options={"indexCompletion": False})
    c.open("use.k", USE)
    print("run inserts:", inserts(ask(c, "run", ("run",))))
    # A name typed before an invocation that is there: the item replaces the
    # name and its `!`, with the macro's name and `!` alone.
    c.change("use.k", 2, USE.replace("    mre_\n", "    mre_!()\n"))
    own = ask(c, "bang", ("run",))
    rng = own.get("textEdit", {}).get("range", {})
    print("bang inserts:", inserts(own), "to", rng.get("end", {}).get("character"))
    print("run clean shutdown:", "yes" if c.stop() == 0 else "no")


def live(root):
    # The live worker's copy: it answers once the first analysis is in.
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1"})
    c.start(options={"indexCompletion": False})
    c.open("use.k", USE)
    print("live settled:", "yes" if c.settle() else "no")
    print("live inserts:", inserts(ask(c, "live", ("live",))))
    # A top-level syntax error elsewhere in the buffer: the file gets no
    # table from this run, the macros come from its analysed one.
    c.change("use.k", 2, USE + "fn broken(\n")
    ask(c, "broken", ("live", "run"))
    print("live clean shutdown:", "yes" if c.stop() == 0 else "no")


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-mre-run-"))
try:
    for n, t in FILES.items():
        with open(os.path.join(root, n), "w") as f:
            f.write(t)
    with open(os.path.join(root, "use.k"), "w") as f:
        f.write(USE)
    run(root)
    live(root)
finally:
    shutil.rmtree(root, ignore_errors=True)
