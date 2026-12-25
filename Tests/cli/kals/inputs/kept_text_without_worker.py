"""Driver for kept_text_without_worker.k: how often one edit of a file that three
entries import runs the entry that has no live worker.

    python3 kept_text_without_worker.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402
from run_count import quiet, runs  # noqa: E402

USE = "import shared::scaled\n\nfn main() -> i32 {\n    return scaled(1)\n}\n"
SHARED = "import m::*\n\npub fn scaled(x: i32) -> i32 {\n    return x * three!()\n}\n"
ENTRIES = ("one.k", "two.k", "three.k")
FILES = {"m.k": "pub macro three!() { 3 }\n", "shared.k": SHARED, **{name: USE for name in ENTRIES}}


def runs_of(c, name):
    return sum(n["method"] == "$/kals/analysed" and os.path.basename(n["params"]["entry"]) == name for n in c.notes)


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-no-worker-"))
try:
    for name, text in FILES.items():
        with open(os.path.join(root, name), "w") as f:
            f.write(text)
    with open(os.path.join(root, "kairo_compile.json"), "w") as f:
        f.write('{ "version": 1, "entries": [ %s ] }\n'
                % ", ".join('{ "entry": "%s", "args": ["-I", "."] }' % name for name in ENTRIES))
    tmp = os.path.join(root, "tmp")
    os.mkdir(tmp)
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1", "TMPDIR": tmp})
    c.start({"debounceMs": 50})
    for name in ENTRIES:
        before = runs(c)
        c.open(name, USE)
        quiet(c, tmp, before, many=100)
    workers = subprocess.run(["pgrep", "-P", str(c.p.pid), "-f", "index-server"], capture_output=True, text=True)
    print("workers:", len(workers.stdout.split()))
    before = runs(c)
    c.open("shared.k", SHARED)
    quiet(c, tmp, before, many=100)
    for version, text in enumerate((SHARED.replace("x: i32", "x: i32, y: i32"), SHARED + "\n// the same again\n"), 2):
        before, mine = runs(c), runs_of(c, "one.k")
        c.change("shared.k", version, text)
        quiet(c, tmp, before, many=100)
        wrong = [name for name in ENTRIES if c.diagnostics(name)]
        print("edit %d: runs of one.k %d, errors in %s" % (version - 1, runs_of(c, "one.k") - mine, ", ".join(wrong) or "none"))
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
