"""Driver for rename_while_check_waits.k: one.k and two.k are entries that both
hold lib.k, and use.k is the second one's alone. What each entry has still to
check is read from `$/kals/analysed`. A machine that stalls can let the second
entry finish between two edits: the rename then has every use, which is right.

    python3 rename_while_check_waits.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile
import time

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402
from analysed import LIMIT, answered, checked, edit, last, wait  # noqa: E402

SHARED = "pub fn shared(v: i32) -> i32 {\n    return v\n}\n"
# The first extension of a type of a file that does not import lib.k
MOVED = "import base::*\n\nextend Base {\n    pub fn twice(self) -> i32 {\n        return self.a * 2\n    }\n}\n\n"
TWO = "import use::other\n\nfn main() -> i32 {\n    return other() + %d\n}\n"
texts = {
    "base.k": "pub class Base {\n    pub var a: i32 = 1\n}\n",
    "lib.k": "import base::*\n\n" + SHARED,
    "one.k": "import lib::shared\n\nfn main() -> i32 {\n    return shared(1)\n}\n",
    "use.k": "import lib::shared\n\npub fn other() -> i32 {\n    return shared(2)\n}\n",
    "two.k": TWO % 0,
}
EVERY = {"lib.k": 1, "one.k": 2, "use.k": 2}


def rename():
    """`every use`, `refused for now`, or what is wrong with the answer."""
    r = c.request("textDocument/rename", dict(c.at("one.k", 3, 12), newName="fresh"), timeout=LIMIT)
    if r is None:
        return "no answer"
    if "__error__" in r:
        why = r["__error__"]["message"]
        return "refused for now" if why.startswith("cannot rename yet") else why
    found = {}
    for uri, edits in r["changes"].items():
        name = os.path.basename(uri)
        lines = texts[name].split("\n")
        for e in edits:
            at, to = e["range"]["start"], e["range"]["end"]
            if lines[at["line"]][at["character"]:to["character"]] != "shared":
                return "%s:%d is no use" % (name, at["line"] + 1)
        found[name] = len(edits)
    return "every use" if found == EVERY else "uses missing: %s" % sorted(found.items())


def rename_when_let():
    """The first answer that is not a refusal for the moment."""
    end = time.time() + LIMIT
    r = rename()
    while r == "refused for now" and time.time() < end:
        c.pump(0.2)
        r = rename()
    return r


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-waits-"))
try:
    for name, text in texts.items():
        with open(os.path.join(root, name), "w") as f:
            f.write(text)
    with open(os.path.join(root, "kairo_compile.json"), "w") as f:
        f.write('{ "version": 1, "entries": [ { "entry": "one.k", "args": ["-I", "."] }, '
                '{ "entry": "two.k", "args": ["-I", "."] } ] }\n')
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1"})
    c.start({"debounceMs": 0})
    for name in ("one.k", "two.k", "lib.k"):
        c.open(name)
    wait(c, lambda: checked(c, "one.k", 0) and checked(c, "two.k", 0))
    print("before the edit:", rename_when_let())

    texts["lib.k"] = MOVED + SHARED
    start = edit(c, "lib.k", 2, texts["lib.k"])
    wait(c, lambda: answered(c, "two.k", start))
    end = time.time() + LIMIT
    version = 1
    while not checked(c, "one.k", start) and time.time() < end:
        version += 1
        texts["two.k"] = TWO % version
        mark = edit(c, "two.k", version, texts["two.k"])
        wait(c, lambda: answered(c, "two.k", mark), 10)
        c.pump(0.2)
    said = rename()
    print("one.k:", last(c, "one.k", start), "\ntwo.k:", last(c, "two.k", start), "\nrename:", said, file=sys.stderr)
    print("while the second entry is typed in:",
          "refused for now, or every use" if said in ("refused for now", "every use") else said)
    print("with nothing due:", rename_when_let())
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
