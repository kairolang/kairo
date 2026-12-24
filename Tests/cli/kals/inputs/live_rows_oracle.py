"""Driver for live_rows_oracle.k: the live index worker against a fresh run.

    python3 live_rows_oracle.py <kals> <Analyzer/Dev>

Every file of the project is open as a buffer, so the live worker's snapshot
holds the file node of each, whatever the width of the graph.
"""
import os
import shutil
import sys
import tempfile

import live_worker

FILES = 30
sys.path.insert(0, sys.argv[2])
import gen_wide  # noqa: E402

# A conditional block, so the nodes have gate rows to compare.
GATED = "extend Point0 requires __builtin_is_declared<Point0>() {\n    pub fn gated0(const self) -> i32 {\n        return self.x\n    }\n}\n"
OLD = "pub fn mix0(a: i32, b: i32) -> i32 {"
# A signature the importers show, and a name their scope rows gain.
NEW = "pub fn mix0(a: i32, b: i32, extra: i32 = 0) -> i32 {"
ADDED = "\npub fn added0() -> i32 {\n    return 0\n}\n"
# A file that only the entry imports: its rows move and gain one.
LEAF_ADDED = "// a line above every declaration\n"
LEAF_FN = "\npub fn added_leaf() -> i32 {\n    return 0\n}\n"

base = tempfile.mkdtemp(prefix="kals-live-rows-")
try:
    root = os.path.join(os.path.realpath(base), "p")
    scratch = os.path.join(os.path.realpath(base), "s")
    os.makedirs(scratch)
    leaf = os.path.join(root, *(gen_wide.generate(root, FILES, 1)[-1] + ".k").split("/"))
    core = os.path.join(root, "core", "c0.k")
    with open(core, "a", encoding="utf-8", newline="\n") as f:
        f.write(GATED)

    paths = sorted(os.path.join(d, n) for d, _, names in os.walk(root) for n in names if n.endswith(".k"))
    bufs = {p: os.path.join(scratch, f"b{i}.k") for i, p in enumerate(paths)}
    for p in paths:
        shutil.copyfile(p, bufs[p])

    exe = sys.argv[1]
    args = ["-I", ".", os.path.join(root, "main.k")]
    where = ["--cwd", root, "--root", root]
    live = live_worker.LiveWorker(exe, scratch, where, args)

    def nodes(doc):
        return {f["path"]: f for f in doc["files"]}

    def compare(edited, before, after):
        fresh = nodes(live_worker.fresh(exe, scratch, where, bufs, args))
        print("file nodes compared:", len(set(after) & set(fresh) & set(paths)))
        print("the edit changed other files' nodes:",
              "yes" if any(p != edited and before.get(p) != after.get(p) for p in paths) else "no")
        print("conditional blocks listed:", "yes" if any(f.get("gates") for f in fresh.values()) else "no")
        differ = [os.path.relpath(p, root) + " " + ",".join(sorted(
            k for k in set(after.get(p, {})) | set(fresh.get(p, {}))
            if after.get(p, {}).get(k) != fresh.get(p, {}).get(k)))
            for p in paths if after.get(p) != fresh.get(p)]
        print("file nodes that differ:", "; ".join(differ) or "none")

    doc, mode, _ = live.step(bufs)
    first = nodes(doc)
    print(f"first check: {mode}, drained")

    with open(bufs[leaf], encoding="utf-8") as f:
        text = f.read()
    live_worker.write(bufs[leaf], LEAF_ADDED + text + LEAF_FN)
    doc, mode, rechecked = live.step(bufs)
    second = nodes(doc)
    print(f"leaf edit: {mode}, drained")
    print("at most 3 files re-checked:", "yes" if rechecked <= 3 else f"no, {rechecked}")
    print("the leaf's node changed:", "yes" if first.get(leaf) != second.get(leaf) else "no")
    compare(leaf, first, second)

    with open(bufs[core], encoding="utf-8") as f:
        text = f.read()
    assert OLD in text
    live_worker.write(bufs[core], text.replace(OLD, NEW) + ADDED)
    doc, mode, rechecked = live.step(bufs)
    print(f"core edit: {mode}, drained")
    print("more than half of the project re-checked:", "yes" if rechecked > FILES // 2 else f"no, {rechecked}")
    compare(core, second, nodes(doc))
    live.close()
finally:
    shutil.rmtree(base, ignore_errors=True)
