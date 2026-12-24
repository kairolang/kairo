"""Driver for live_kept_diagnostics.k, live_reopened_rows.k and
worker_without_root.k: what the live index worker keeps between requests.

    python3 live_kept.py <kals> diagnostics|reopened|rootless
"""
import os
import shutil
import sys
import tempfile

from live_worker import LiveWorker, fresh, write

exe, what = sys.argv[1:]
base = os.path.realpath(tempfile.mkdtemp(prefix="kals-live-kept-"))
root, away, scratch = (os.path.join(base, d) for d in ("p", "away", "s"))
os.makedirs(scratch)
main, lib = os.path.join(root, "main.k"), os.path.join(away, "lib.k")
args = ["-I", root, "-I", away, main]


def buffer(name, text):
    path = os.path.join(scratch, name)
    write(path, text)
    return path


def node(doc, path):
    return next((f for f in doc["files"] if f["path"] == path), None)


def diagnostics():
    """A file keeps its errors over an edit of it that is about neither."""
    text = "fn main() -> i32 {\n    var a: i32 = nothing_here\n    var b: i32 = nor_here\n    return 0\n}\n"
    write(main, text)
    where = ["--cwd", root, "--root", root]
    live = LiveWorker(exe, scratch, where, args)
    opened = {main: buffer("b0.k", text)}
    first, mode, _ = live.step(opened)
    print("first check:", mode, len(first["diagnostics"]), "errors")
    buffer("b0.k", text.replace("return 0", "return 1"))
    after, mode, _ = live.step(opened)
    print("edit:", mode, len(after["diagnostics"]), "errors")
    print("as a fresh run:", "yes" if after["diagnostics"] == fresh(exe, scratch, where, opened, args)["diagnostics"] else "no")
    live.close()


def reopened():
    """A file outside the root is open, closed with another text on the disk,
    and opened again with that text."""
    old = "pub fn first() -> i32 {\n    return 1\n}\n"
    new = "// a line above\n\n" + old + "\npub fn second() -> i32 {\n    return 2\n}\n"
    text = "import lib::*\n\nfn main() -> i32 {\n    return first()\n}\n"
    write(main, text)
    write(lib, old)
    where = ["--cwd", root, "--root", root]
    live = LiveWorker(exe, scratch, where, args)
    entry = {main: buffer("b0.k", text)}
    both = dict(entry, **{lib: buffer("b1.k", old)})
    print("open:", "rows" if node(live.step(both)[0], lib) else "no rows")
    write(lib, new)
    print("closed:", "rows" if node(live.step(entry)[0], lib) else "no rows")
    buffer("b1.k", new)
    after = node(live.step(both)[0], lib)
    print("open again:", "rows" if after else "no rows")
    print("as a fresh run:", "yes" if after == node(fresh(exe, scratch, where, both, args), lib) else "no")
    live.close()


def rootless():
    """Without --root the snapshot has rows for the open buffers alone."""
    text = "import lib::*\n\nfn main() -> i32 {\n    return first()\n}\n"
    write(main, text)
    write(lib, "pub fn first() -> i32 {\n    return 1\n}\n")
    opened = {main: buffer("b0.k", text)}
    for name, where in (("no root", ["--cwd", root]), ("a root", ["--cwd", root, "--root", base])):
        live = LiveWorker(exe, scratch, where, args)
        for how, doc in (("run", fresh(exe, scratch, where, opened, args)), ("live", live.step(opened)[0])):
            print(f"{name}, {how}: {len(doc['files'])} files, every file indexed: {'yes' if doc['wide'] else 'no'}")
        live.close()


try:
    {"diagnostics": diagnostics, "reopened": reopened, "rootless": rootless}[what]()
finally:
    shutil.rmtree(base, ignore_errors=True)
