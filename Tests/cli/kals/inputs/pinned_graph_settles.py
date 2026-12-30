"""Driver for pinned_graph_settles.k: how many runs one edit starts when the
graph's files are at most WIDE_INDEX_LIMIT and, counted with the module.k files
read for a pin, more.

    python3 pinned_graph_settles.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402
from run_count import quiet, runs  # noqa: E402

LIMIT = 96   # Analyzer/Tuning.k, WIDE_INDEX_LIMIT
LIBS = 35    # a file and a pin each; the prelude adds about 40 and 15
LEAVES = 60  # a file each: with them the graph is wide by any count


def write(root, name, text):
    path = os.path.join(root, name)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)


def main_text(leaves):
    out = "".join("import pin%d::leaf::v%d\n" % (i, i) for i in range(LIBS))
    out += "".join("import w%d::w%d\n" % (i, i) for i in range(leaves))
    return out + "\nfn main() -> i32 {\n    return v0()\n}\n"


def project(root, listed):
    for i in range(LIBS):
        write(root, "lib%d/module.k" % i, "module pin%d\n" % i)
        write(root, "lib%d/leaf.k" % i, "pub fn v%d() -> i32 {\n    return %d\n}\n" % (i, i))
    for i in range(LEAVES):
        write(root, "w%d.k" % i, "pub fn w%d() -> i32 {\n    return %d\n}\n" % (i, i))
    write(root, "main.k", main_text(0))
    write(root, "other.k", "fn main() -> i32 {\n    return 0\n}\n")
    write(root, "kairo_compile.json",
          '{ "version": 1, "entries": [ { "entry": "%s", "args": ["-I", "."] } ] }\n' % ("main.k" if listed else "other.k"))


def snapshot(c):
    s = c.request("$/kals/snapshot", {"textDocument": {"uri": c.uri("main.k")}}) or {"deps": [], "files": []}
    pins = sum(p.endswith("module.k") for p in s["deps"])
    # normcase: kals writes "/" in a path on every host
    rows = sum(os.path.normcase(f["path"]).startswith(os.path.normcase(c.root)) for f in s["files"])
    return len(s["deps"]), len(s["deps"]) - pins, rows


def session(title, listed, live, steps):
    root = os.path.realpath(tempfile.mkdtemp(prefix="kals-pinned-"))
    try:
        project(root, listed)
        tmp = os.path.join(root, "tmp")
        os.mkdir(tmp)
        c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": live, "TMPDIR": tmp})
        c.start({"debounceMs": 50})
        c.open("main.k", main_text(0))
        quiet(c, tmp, 0)
        inputs, files, _ = snapshot(c)
        print(title)
        print("  more than %d inputs, at most %d of them files:" % (LIMIT, LIMIT),
              "yes" if inputs > LIMIT >= files else "no (%d, %d)" % (inputs, files))
        for version, (what, leaves) in enumerate(steps, 2):
            before = runs(c)
            c.change("main.k", version, main_text(leaves) + "\n" * version)
            n = quiet(c, tmp, before)
            print("  %s: runs %s, project files indexed %d" % (what, n, snapshot(c)[2]))
        print("  clean shutdown:", "yes" if c.stop() == 0 else "no")
    finally:
        shutil.rmtree(root, ignore_errors=True)


session("a project's entry, a process per run", True, "0",
        [("one edit", 0), ("grown over the limit", LEAVES), ("an edit there", LEAVES), ("back under it", 0), ("one more edit", 0)])
session("a project's entry, a live worker", True, "1", [("one edit", 0), ("grown over the limit", LEAVES), ("back under it", 0)])
session("a file no entry lists, beside a live worker", False, "1", [("one edit", 0)])
