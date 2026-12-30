#!/usr/bin/env python3
"""The zero-overhead bench for sys on Linux: each operation of hot.k through
sys and through the os call it makes, by user-space instructions and by
syscalls per operation.

    python3 Tests/sys/bench/run.py --kairo <kairo> [--out DIR] [op ...]
    python3 Tests/sys/bench/run.py --check-calls --exe <hot> [op ...]
    python3 Tests/sys/bench/run.py --check-instr --exe <hot> op=max ...

The cost of one operation is (run of 2n - run of n) / n, so process start
and the setup outside the loop cancel. Instructions come from
`perf stat -e instructions:u` (valgrind's callgrind when perf cannot count),
syscalls from `strace -f -c`. The table is Markdown on stdout.

--check-calls counts syscalls only, on a hot.k built already, and exits 1
when sys makes more per operation than the os calls do, past EXTRA.

--check-instr counts user-space instructions per operation with perf, on a
hot.k built already (with -D KAIRO_SYS_TEST for poll_epoll), and exits 1 when
an operation takes more than its budget.
"""

import argparse
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", "..", ".."))

# op -> iterations for the instruction runs (the strace runs use a tenth)
OPS = {
    "read": 200000, "write": 200000, "open_close": 50000, "metadata": 50000,
    "monotonic_ns": 1000000, "rand": 200000, "page_size": 1000000,
    "map": 50000, "sync": 200000, "net": 50000, "thread": 2000,
    "poll": 50000, "poll_epoll": 50000,
}


# syscalls sys may make per operation beyond the os calls. thread: where the
# libc is not known to block every signal inside pthread_create, sys does it
# around the call and the new thread restores the mask (rt_sigprocmask 3
# times). musl does it itself, so there sys adds none; glibc does from 2.32,
# but a gnu program built on the 2.31 floor runs on 2.31, so sys keeps it.
EXTRA = {"thread": 3}
# the operations --check-calls runs; poll_epoll needs a test build
CALL_OPS = ["read", "write", "open_close", "metadata", "rand", "map", "sync", "net", "thread", "poll"]


def check_calls(exe, ops):
    bad = False
    for what in ops:
        n = 200
        sc = per_op_calls(exe, what, "sys", n)
        dc = per_op_calls(exe, what, "os", n)
        s, d = sum(sc.values()), sum(dc.values())
        ok = s <= d + EXTRA.get(what, 0) + 0.5     # join may or may not wait on the futex
        fmt = lambda c: " ".join("%s %.2g" % (k, v) for k, v in sorted(c.items())) or "-"
        print("%s: sys %.2g (%s) os %.2g (%s)%s" % (what, s, fmt(sc), d, fmt(dc), "" if ok else "  FAIL"))
        bad |= not ok
    return 1 if bad else 0


def check_instr(exe, budgets):
    bad = False
    for b in budgets:
        what, most = b.split("=")
        n = OPS[what]
        si = per_op(lambda k: instructions(exe, what, "sys", k, True), n)
        ok = round(si) <= float(most)     # the count is whole: a few start-up instructions differ between the runs
        print("%s: %s %s" % (what, "within" if ok else "over", most) + ("" if ok else "  FAIL (%.1f)" % si))
        bad |= not ok
    return 1 if bad else 0


def build(kairo, out, test_build):
    sysdir = os.path.join(out, "sys")
    if not os.path.isdir(sysdir):
        subprocess.check_call([sys.executable, os.path.join(ROOT, "Scripts", "gen.py"),
                               "sys", "gen", "--out", sysdir], stdout=subprocess.DEVNULL)
    exe = os.path.join(out, "hot_t" if test_build else "hot")
    lib = os.path.join(ROOT, "Lib")
    cmd = [kairo, "--builtins-dir=" + os.path.join(lib, "builtin"),
           "--std-dir=" + os.path.join(lib, "std"), "--os-dir=" + os.path.join(lib, "os"),
           "--sys-dir", sysdir, "-O2", os.path.join(HERE, "hot.k"), "-o", exe]
    if test_build:
        cmd.insert(1, "-DKAIRO_SYS_TEST")
    subprocess.check_call(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return exe


def perf_ok():
    if not shutil.which("perf"):
        return False
    r = subprocess.run(["perf", "stat", "-x,", "-e", "instructions:u", "true"],
                       capture_output=True, text=True)
    return r.returncode == 0 and "not supported" not in r.stderr and "<not" not in r.stderr


def instructions(exe, what, side, n, use_perf):
    if use_perf:
        r = subprocess.run(["perf", "stat", "-x,", "-e", "instructions:u", exe, what, side, str(n)],
                           capture_output=True, text=True, check=True)
        for line in r.stderr.splitlines():
            if "instructions" in line:
                return int(line.split(",")[0])
        raise RuntimeError(r.stderr)
    tmp = exe + ".cg.out"
    r = subprocess.run(["valgrind", "--tool=callgrind", "--callgrind-out-file=" + tmp, exe,
                        what, side, str(n)], capture_output=True, text=True, check=True)
    os.unlink(tmp)
    m = re.search(r"Collected : (\d+)", r.stderr)
    return int(m.group(1))


def syscalls(exe, what, side, n):
    """syscall name -> count, threads included"""
    r = subprocess.run(["strace", "-f", "-c", "-U", "name,calls", exe, what, side, str(n)],
                       capture_output=True, text=True, check=True)
    out = {}
    for line in r.stderr.splitlines():
        parts = line.split()
        if len(parts) == 2 and parts[1].isdigit() and parts[0] not in ("total", "syscall"):
            out[parts[0]] = int(parts[1])
    return out


def per_op(f, n):
    """per-operation value of f(n), from runs of n and 2n"""
    return (f(2 * n) - f(n)) / n


def per_op_calls(exe, what, side, n):
    a = syscalls(exe, what, side, n)
    b = syscalls(exe, what, side, 2 * n)
    return {k: (b.get(k, 0) - a.get(k, 0)) / n for k in set(a) | set(b) if b.get(k, 0) != a.get(k, 0)}


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--kairo")
    ap.add_argument("--check-calls", action="store_true")
    ap.add_argument("--check-instr", action="store_true")
    ap.add_argument("--exe")
    ap.add_argument("--out", default=os.path.join(ROOT, "build", "sys-bench"))
    ap.add_argument("ops", nargs="*")
    a = ap.parse_args()
    if a.check_calls:
        return check_calls(a.exe, a.ops or CALL_OPS)
    if a.check_instr:
        return check_instr(a.exe, a.ops)
    os.makedirs(a.out, exist_ok=True)
    exe = build(a.kairo, a.out, False)
    exe_t = build(a.kairo, a.out, True)
    use_perf = perf_ok()
    print("| operation | sys instr | direct instr | delta | syscalls sys | syscalls direct |")
    print("| --- | --- | --- | --- | --- | --- |")
    for what in a.ops or OPS:
        n = OPS[what]
        x = exe_t if what == "poll_epoll" else exe
        si = per_op(lambda k: instructions(x, what, "sys", k, use_perf), n)
        di = per_op(lambda k: instructions(x, what, "os", k, use_perf), n)
        sc = per_op_calls(x, what, "sys", max(n // 10, 200))
        dc = per_op_calls(x, what, "os", max(n // 10, 200))
        fmt = lambda c: " ".join("%s %.2g" % (k, v) for k, v in sorted(c.items())) or "-"
        print("| %s | %.1f | %.1f | %+.1f | %s | %s |" % (what, si, di, si - di, fmt(sc), fmt(dc)))
        sys.stdout.flush()


if __name__ == "__main__":
    sys.exit(main())
