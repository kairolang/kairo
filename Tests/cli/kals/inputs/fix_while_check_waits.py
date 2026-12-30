"""Driver for fix_while_check_waits.k: the code actions of main.k right after
the first answer to an edit of a.k, and once nothing is due. The files behind
the first answer wait for KALS_DEBUG_LIVE_SLICE_DELAY_MS; a machine that stalls
can let them finish first, and what is offered then is right.

    python3 fix_while_check_waits.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402
from analysed import LIMIT, answered, checked, edit, last, wait  # noqa: E402

A = """import base::*

%spub class A {
    pub var n: i32 = 1

    priv fn secret(self) -> i32 {
        return self.n
    }
}

pub macro body!() { %d }
"""
# Each the first extension of a type of a file that does not import a.k
FIRST = "extend One {\n    pub fn twice(self) -> i32 {\n        return self.a * 2\n    }\n}\n\n"
SECOND = "extend Two {\n    pub fn twice(self) -> i32 {\n        return self.b * 2\n    }\n}\n\n"
texts = {
    "base.k": "pub class One {\n    pub var a: i32 = 1\n}\n\npub class Two {\n    pub var b: i32 = 1\n}\n",
    "a.k": A % ("", 7),
    "main.k": "import a::*\n\nfn main() -> i32 {\n    var a = A()\n    return a.secret() + body!()\n}\n",
}


def said(title, word, right):
    """What the action `title` at `word` in main.k's return line does: `right`
    lists its edits as (file, the text in the range now, the new text)."""
    at = {"line": 4, "character": texts["main.k"].split("\n")[4].index(word) + 1}
    acts = c.request("textDocument/codeAction", {"textDocument": {"uri": c.uri("main.k")}, "range": {"start": at, "end": at},
                                                 "context": {"diagnostics": []}}, timeout=LIMIT)
    if not isinstance(acts, list):
        return "answered with %s" % acts
    for a in acts:
        if a["title"] == title:
            got = []
            for uri, edits in a["edit"]["changes"].items():
                name = os.path.basename(uri)
                for e in edits:
                    s, t = e["range"]["start"], e["range"]["end"]
                    got.append((name, texts[name].split("\n")[s["line"]][s["character"]:t["character"]], e["newText"].strip()))
            return "right" if got == right else "wrong: %s" % got
    return "not offered"


def both(body):
    return (said("make 'secret' public", "secret", [("a.k", "priv", "pub")]),
            said("Expand macro here", "body!", [("main.k", "body!()", str(body))]))


def waiting(what, version, body):
    """Edits a.k and prints the actions before the whole check and after."""
    start = edit(c, "a.k", version, texts["a.k"])
    wait(c, lambda: answered(c, "main.k", start))
    fix, expansion = both(body)
    print(last(c, "main.k", start), "\nfix %s, expansion %s" % (fix, expansion), file=sys.stderr)
    print(what + ", main.k waits:", "right or not offered" if {fix, expansion} <= {"right", "not offered"}
          else "fix %s, expansion %s" % (fix, expansion))
    wait(c, lambda: checked(c, "main.k", start))
    print("with nothing due: fix %s, expansion %s" % both(body))


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-fix-"))
try:
    for name, text in texts.items():
        with open(os.path.join(root, name), "w") as f:
            f.write(text)
    with open(os.path.join(root, "kairo_compile.json"), "w") as f:
        f.write('{ "version": 1, "entries": [ { "entry": "main.k", "args": ["-I", "."] } ] }\n')
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1", "KALS_DEBUG_LIVE_SLICE_DELAY_MS": "1000"})
    c.start({"debounceMs": 0})
    c.open("main.k")
    c.open("a.k")
    wait(c, lambda: checked(c, "main.k", 0))
    print("before an edit: fix %s, expansion %s" % both(7))
    texts["a.k"] = A % (FIRST, 7)
    waiting("the member moved", 2, 7)
    texts["a.k"] = A % (FIRST + SECOND, 8)
    waiting("the macro changed", 3, 8)
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
