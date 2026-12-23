"""Driver for aside_refused_settles.k: a live worker that can make no copy of
itself, as on a platform without fork, and a text that would be tried in one.

    python3 aside_refused_settles.py <Analyzer/Dev> <kals>
"""
import glob
import os
import re
import resource
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402
from run_count import quiet, runs  # noqa: E402

MACROS = "pub macro three!() { 3 }\n\npub fn plain() -> i32 {\n    return 1\n}\n"
MAIN = "import m::*\n\nfn main() -> i32 {\n    var a = plain()\n    return a\n}\n"


def write(root, name, text):
    with open(os.path.join(root, name), "w") as f:
        f.write(text)


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-aside-"))
try:
    tmp = os.path.join(root, "tmp")
    os.mkdir(tmp)
    write(root, "m.k", MACROS)
    write(root, "main.k", MAIN)
    write(root, "kairo_compile.json", '{ "version": 1, "entries": [ { "entry": "main.k", "args": ["-I", "."] } ] }\n')
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1", "TMPDIR": tmp})
    c.start({"debounceMs": 50})
    c.open("main.k", MAIN)
    quiet(c, tmp, 0)
    with open(glob.glob(os.path.join(tmp, "kals*", "trace.log"))[0]) as f:
        pid = int(re.search(r"live worker started pid=(\d+)", f.read()).group(1))
    # No fork from here on. For root the limit does not hold: the copy is made,
    # finds the text whole, and the answers are the same two.
    resource.prlimit(pid, resource.RLIMIT_NPROC, (0, 0))

    # The macro is another file's, so the syntax pass is not sure that the text
    # parses; the undeclared name is found only when the text is checked.
    before = runs(c)
    c.change("main.k", 2, MAIN.replace("plain()", "three!() + nope"))
    print("answers to one edit:", quiet(c, tmp, before))
    print("the text is checked:", "yes" if [d for d in c.diagnostics("main.k") or [] if "nope" in d["message"]] else "no")
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
