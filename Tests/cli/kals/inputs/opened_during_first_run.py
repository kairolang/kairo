"""Driver for opened_during_first_run.k: use.k is opened during the first check of
main.k, which KALS_DEBUG_INDEX_DELAY_MS holds, and asked about once nothing runs.

    python3 opened_during_first_run.py <Analyzer/Dev> <kals> <KALS_LIVE_CHECK> <how>

`same`: with the text on disk. `other`: with a function more above, so a position
answered from the disk's rows gives another name. `large`: `same`, in a graph over
WIDE_INDEX_LIMIT. `no-copy`: before the check starts, with other line ends than the
disk's, and no copy of the worker (KALS_DEBUG_LIVE_NO_COPY).
"""
import os
import shutil
import sys
import tempfile
import time

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402
from run_count import going, quiet, runs  # noqa: E402

how = sys.argv[4]
LEAVES = 120 if how == "large" else 0
USE = "import a::*\n\nfn one() -> i32 {\n    return 1\n}\n\npub fn used() -> i32 {\n    var n = one() as i32\n    return body!() + n\n}\n"
OPENED = USE.replace("pub fn used", "fn above() -> i32 {\n    return 1\n}\n\npub fn used") if how == "other" else USE
FILES = {"use.k": USE, "a.k": "pub macro body!() { 7 }\n",
         "main.k": "import use::used\n" + "".join("import leaf%d::*\n" % i for i in range(LEAVES))
                   + "\nfn main() -> i32 {\n    return used()\n}\n",
         "kairo_compile.json": '{ "version": 1, "entries": [ { "entry": "main.k", "args": ["-I", "."] } ] }\n'}
FILES.update({"leaf%d.k" % i: "pub fn leaf%d() -> i32 {\n    return %d\n}\n" % (i, i) for i in range(LEAVES)})


def ask(method, **params):
    got = c.request("textDocument/" + method, dict(params, textDocument={"uri": c.uri("use.k")}), timeout=60)
    return got if got and "__error__" not in got else {}


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-opened-"))
try:
    for name, text in FILES.items():
        with open(os.path.join(root, name), "w", newline="\r\n" if how == "no-copy" else "\n") as f:
            f.write(text)
    tmp = os.path.join(root, "tmp")
    os.mkdir(tmp)
    env = {"KALS_LIVE_CHECK": sys.argv[3], "KALS_DEBUG_INDEX_DELAY_MS": "4000", "TMPDIR": tmp}
    if how == "no-copy":
        env["KALS_DEBUG_LIVE_NO_COPY"] = "1"
    c = Client(sys.argv[2], root, env=env)
    c.start({"debounceMs": 500 if how == "no-copy" else 0})
    c.open("main.k", FILES["main.k"])
    if how != "no-copy":
        end = time.time() + 60
        while time.time() < end and not going(tmp):
            c.pump(0.05)
        c.pump(0.5)
    c.open("use.k", OPENED)
    c.barrier()
    print("opened before the first check landed:", "yes" if not runs(c) else "no")
    n = quiet(c, tmp, 0)
    lines = OPENED.split("\n")
    line = next(i for i, l in enumerate(lines) if "fn used" in l)
    hover = str(ask("hover", position={"line": line, "character": 8}).get("contents", "not answered"))
    print("hover:", "right" if "fn used" in hover else hover)
    print("colors:", "yes" if ask("semanticTokens/full").get("data") else "no")
    span = {"start": {"line": 0, "character": 0}, "end": {"line": len(lines) - 1, "character": 0}}
    titles = {a["title"] for a in ask("codeAction", range=span, context={"diagnostics": []}) or []}
    print("actions:", ", ".join(w for t, w in (("Expand macro here", "expand"), ("remove the cast", "fix")) if t in titles) or "none")
    print("at rest:", "yes" if n.isdigit() else n)
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
