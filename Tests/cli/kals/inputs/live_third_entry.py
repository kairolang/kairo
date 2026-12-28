"""Driver for live_third_entry.k: three project entries, one after another,
with room for two live workers. What analyses an edit is read from
`$/kals/analysed`: a live worker's has a `mode`, a process per run's none.

    python3 live_third_entry.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

TEXT = """fn twice(v: i32) -> i32 {
    return v * 2
}

fn main() -> i32 {
    return twice(%d)
}
"""


def mode(c, act):
    start = len(c.notes)
    act()
    c.settle()
    got = [n["params"] for n in c.notes[start:] if n["method"] == "$/kals/analysed"]
    return got[-1].get("mode", "process") if got else "nothing"


version = 1


def change(c, name):
    global version
    version += 1
    c.change(name + ".k", version, TEXT % version)


def edited(c, name, first):
    """The modes of the run `first` causes and of the edit after it."""
    a = mode(c, first)
    b = mode(c, lambda: change(c, name))
    print("%s: %s, then %s" % (name, a, b))


def hover(c, name):
    r = c.request("textDocument/hover", c.at(name + ".k", 5, 12))
    print("hover in %s, without a worker: %s" % (name, "yes" if r and "twice" in str(r) else "no"))


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-third-"))
try:
    names = ("a", "b", "c")
    for name in names:
        with open(os.path.join(root, name + ".k"), "w") as f:
            f.write(TEXT % 1)
    with open(os.path.join(root, "kairo_compile.json"), "w") as f:
        f.write('{ "version": 1, "entries": [ %s ] }\n'
                % ", ".join('{ "entry": "%s.k", "args": [] }' % n for n in names))
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1"})
    c.start(options={"debounceMs": 0})
    for name in names:
        edited(c, name, lambda: c.open(name + ".k"))
    workers = subprocess.run(["pgrep", "-P", str(c.p.pid), "-f", "index-server"], capture_output=True, text=True)
    print("workers:", len(workers.stdout.split()))
    # b and c hold the two; a is edited again and takes b's, used less recently.
    hover(c, "a")
    edited(c, "a", lambda: change(c, "a"))
    hover(c, "b")
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
