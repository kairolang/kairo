"""Driver for fix_on_moved_line.k: the actions of main.k and use.k after each edit.
KALS_DEBUG_INDEX_DELAY_MS makes a run last longer than a request waits, so what
is asked for before a run is answered from the run before; a machine that stalls
can let the run finish first, and what is offered is right then.

    python3 fix_on_moved_line.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile
import time

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402
from analysed import LIMIT, checked, edit, wait  # noqa: E402

TEXT = """import use::used

fn one() -> i32 {
    return 1
}

fn main() -> i32 {
    var n = one() as i32
    return n + used()
}

fn below() -> i32 {
    return 2
}
"""
MOVED = "// a line more\n" + TEXT
BROKEN = MOVED.replace("return 2\n", "return 2 +\n")  # not in the function with the cast
USE = "import a::*\n\npub fn used() -> i32 {\n    return body!()\n}\n"
MACRO = "pub macro body!() { %d }\n"


def action(name, text, title, cut, new):
    """Whether the action `title` replaces `cut` in `text`, which is the file
    `name`, by `new`, asked for over the whole file."""
    span = {"start": {"line": 0, "character": 0}, "end": {"line": text.count("\n"), "character": 0}}
    acts = c.request("textDocument/codeAction", {"textDocument": {"uri": c.uri(name)}, "range": span,
                                                 "context": {"diagnostics": []}}, timeout=LIMIT)
    if not isinstance(acts, list):
        return "answered with %s" % acts
    for a in acts:
        if a["title"] == title:
            (e,), = a["edit"]["changes"].values()
            s, t = e["range"]["start"], e["range"]["end"]
            got = text.split("\n")[s["line"]][s["character"]:t["character"]].strip(), e["newText"].strip()
            return "right" if got == (cut, new) else "wrong: '%s' in line %d becomes '%s'" % (got[0], s["line"] + 1, got[1])
    return "not offered"


def fix(text):
    return action("main.k", text, "remove the cast", "as i32", "")


def expansion(body):
    return action("use.k", USE, "Expand macro here", "body!()", str(body))


def early(said):
    return "right or not offered" if said in ("right", "not offered") else said


def rest(ask, *args):
    """The answer with no edit to come: a run still going may offer nothing yet."""
    end = time.time() + LIMIT
    said = ask(*args)
    while said == "not offered" and time.time() < end:
        c.pump(0.2)
        said = ask(*args)
    return said


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-moved-"))
try:
    for name, text in {"main.k": TEXT, "use.k": USE, "a.k": MACRO % 7}.items():
        with open(os.path.join(root, name), "w") as f:
            f.write(text)
    with open(os.path.join(root, "kairo_compile.json"), "w") as f:
        f.write('{ "version": 1, "entries": [ { "entry": "main.k", "args": ["-I", "."] } ] }\n')
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1", "KALS_DEBUG_INDEX_DELAY_MS": "8000"})
    c.start({"debounceMs": 0})
    for name in ("main.k", "use.k", "a.k"):
        c.open(name)
    wait(c, lambda: checked(c, "main.k", 0))
    print("opened: fix %s, expansion %s" % (rest(fix, TEXT), rest(expansion, 7)))
    start = edit(c, "main.k", 2, MOVED)
    print("a line added above, before the run: fix", early(fix(MOVED)))
    wait(c, lambda: checked(c, "main.k", start))
    print("after the run: fix", rest(fix, MOVED))
    start = edit(c, "a.k", 2, MACRO % 8)
    print("the macro changed, before the run: expansion", early(expansion(8)))
    wait(c, lambda: checked(c, "main.k", start))
    print("after the run: expansion", rest(expansion, 8))
    start = edit(c, "main.k", 3, BROKEN)
    wait(c, lambda: checked(c, "main.k", start))
    print("a syntax error below: fix", rest(fix, BROKEN))
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
