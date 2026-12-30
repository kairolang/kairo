# Driver of rename_after_kept_text.k: argv[1] is Analyzer/Dev, argv[2] kals,
# argv[3] how long a live worker waits before each file it checks behind an
# edit: with it, the workers' last answers land after the process's.
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402
from run_count import quiet, runs  # noqa: E402

USE = "import shared::scaled\n\nfn main() -> i32 {\n    return scaled(1)\n}\n"
SHARED = "import m::*\n\npub fn scaled(x: i32) -> i32 {\n    return x * three!()\n}\n"
ENTRIES = ("one.k", "two.k", "three.k")
FILES = {"m.k": "pub macro three!() { 3 }\n", "shared.k": SHARED, **{name: USE for name in ENTRIES}}


def asked(c, when):
    may = c.request("textDocument/prepareRename", c.at("shared.k", 2, 8))
    print("%s: a rename is offered: %s" % (when, "yes" if may else "no"))
    r = c.request("textDocument/rename", {**c.at("shared.k", 2, 8), "newName": "sized"}) or {}
    if "__error__" in r:
        print("%s: refused: %s" % (when, r["__error__"]["message"]))
    else:
        edits = sorted("%s %d" % (os.path.basename(uri), len(e)) for uri, e in r.get("changes", {}).items())
        print("%s: edits: %s" % (when, ", ".join(edits) or "none"))
    where = c.at("shared.k", 3, 17)
    spot = {"start": where["position"], "end": where["position"]}
    acts = c.request("textDocument/codeAction", {"textDocument": where["textDocument"], "range": spot, "context": {"diagnostics": []}})
    print("%s: actions at the macro: %s" % (when, ", ".join(sorted(a["title"] for a in acts or [])) or "none"))


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-kept-rename-"))
try:
    for name, text in FILES.items():
        with open(os.path.join(root, name), "w") as f:
            f.write(text)
    with open(os.path.join(root, "kairo_compile.json"), "w") as f:
        f.write('{ "version": 1, "entries": [ %s ] }\n'
                % ", ".join('{ "entry": "%s", "args": ["-I", "."] }' % name for name in ENTRIES))
    tmp = os.path.join(root, "tmp")
    os.mkdir(tmp)
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1", "KALS_DEBUG_LIVE_SLICE_DELAY_MS": sys.argv[3], "TMPDIR": tmp})
    c.start({"debounceMs": 50})
    for name in ENTRIES:
        before = runs(c)
        c.open(name, USE)
        quiet(c, tmp, before, many=100)
    before = runs(c)
    c.open("shared.k", SHARED)
    quiet(c, tmp, before, many=100)
    asked(c, "opened")
    before = runs(c)
    c.change("shared.k", 2, SHARED + "\n// a line more\n")
    quiet(c, tmp, before, many=100)
    asked(c, "typed")
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
