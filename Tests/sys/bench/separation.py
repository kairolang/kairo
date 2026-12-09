#!/usr/bin/env python3
"""sys::watch's separation (SYSGEN-4 R9), measured as os's was: the compiler's
user-space instructions and peak memory type-checking a file that imports
one module.

    separation.py --sys DIR --without DIR --tmp DIR -- <kairo command...>

--sys is the generated sys tree, --without the same tree with watch.k taken
out. Importing sys::fs or sys::poll must cost the same with and without
watch in the tree (within 1 percent: the count varies a little run to run),
and importing sys::watch at most 1.5 times the instructions and 1.2 times
the memory of importing sys::fs, which it builds on. Exits 1 when a bound
is passed.
"""

import argparse
import os
import subprocess
import sys

FILES = {
    "fs": "import sys::fs\n\nfn main() -> i32 {\n    return 0\n}\n",
    "poll": "import sys::poll\n\nfn main() -> i32 {\n    return 0\n}\n",
    "watch": "import sys::watch\n\nfn main() -> i32 {\n    return 0\n}\n",
}


def measure(cmd, sysdir, path):
    """(instructions, peak KB) of one type-check"""
    argv = ["perf", "stat", "-x,", "-e", "instructions:u"] + cmd + ["--sys-dir", sysdir, "--type-check-only", path]
    p = subprocess.Popen(argv, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
    err = p.stderr.read()
    _, status, ru = os.wait4(p.pid, 0)
    if status != 0:
        sys.exit("type-check failed: %s\n%s" % (" ".join(argv), err))
    for line in err.splitlines():
        if "instructions" in line:
            return int(line.split(",")[0]), ru.ru_maxrss
    sys.exit("perf gave no count:\n" + err)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sys", required=True)
    ap.add_argument("--without", required=True)
    ap.add_argument("--tmp", required=True)
    ap.add_argument("cmd", nargs=argparse.REMAINDER)
    a = ap.parse_args()
    cmd = a.cmd[1:] if a.cmd and a.cmd[0] == "--" else a.cmd
    paths = {}
    for name, text in FILES.items():
        paths[name] = os.path.join(a.tmp, "only_%s.k" % name)
        with open(paths[name], "w") as f:
            f.write(text)

    bad = False
    for name in ("fs", "poll"):
        measure(cmd, a.sys, paths[name])     # the first run warms the cache
        with_i, _ = measure(cmd, a.sys, paths[name])
        without_i, _ = measure(cmd, a.without, paths[name])
        ok = abs(with_i - without_i) <= without_i // 100
        print("%s: the same with watch %s" % (name, ok) + ("" if ok else "  (%d against %d)" % (with_i, without_i)))
        bad |= not ok

    fs_i, fs_kb = measure(cmd, a.sys, paths["fs"])
    measure(cmd, a.sys, paths["watch"])
    w_i, w_kb = measure(cmd, a.sys, paths["watch"])
    ok = w_i <= fs_i * 3 // 2 and w_kb <= fs_kb * 6 // 5
    print("watch: within its bounds %s" % ok + ("" if ok else "  (%.2f x the instructions, %.2f x the memory of fs)" % (w_i / fs_i, w_kb / fs_kb)))
    bad |= not ok
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
