#!/usr/bin/env python3
"""Checks the hot path of generated sys functions on x86_64 (SYSGEN-4 R3:
the inlined part is the call, one success test and one branch; the rest is
out of line and cold).

    check_shape.py <llvm-objdump> <shape.o> <shape.ll>

shape.o and shape.ll are Tests/sys/bench/shape.k built with -O2, once as an
object and once as LLVM IR. For each operation the sys wrapper:
  - takes at most BUDGET more instructions than the os wrapper from its
    entry to its return when the call succeeds at once;
  - tests the os call's result right after the call, and branches;
  - calls nothing but the os call and functions the IR marks `cold`.
Prints one line per operation and exits 1 when a rule is broken.
"""

import re
import subprocess
import sys

# extra instructions the sys side may take on success, each exactly the count
# measured on x86-64 baseline: one more (a load of ERR_MIN) fails. An
# interrupted call is retried out of line, so on success nothing is kept across
# a call: read and write pay the test, its branch and the moves around them. send and recv also pay for the socket kept
# for their outcome and for the merge of the retry's result: a six-argument
# syscall leaves no caller-saved register free, and the retry's result reaches
# the return through a phi, so the backend calls the retry instead of jumping
# to it. Inside a caller's loop those saves leave the loop and the cost is the
# test and the branch alone (Tests/sys/bench/run.py).
# read and recv are @always_inline, which leaves the empty-buffer arm of the
# slice a branch, not a select: that arm is as long as the non-empty one, which
# is the path a real call takes.
BUDGET = {"read": 10, "write": 6, "monotonic_ns": 2, "map": 12, "send": 13, "recv": 16}
# the os call itself, which both sides make
OS_CALL = re.compile(r"^syscall\b")
OS_FN = "clock_gettime"


def functions(objdump, obj):
    """wrapper name -> [(instruction, relocation symbol or None, address)]"""
    out = subprocess.run([objdump, "-d", "-r", "--no-show-raw-insn", "-M", "intel", obj],
                         capture_output=True, text=True, check=True).stdout
    fns, cur = {}, None
    for line in out.splitlines():
        m = re.match(r"^[0-9a-f]+ <_ZN5shape(\d+)(\w+)>:$", line)
        if m:
            cur = fns.setdefault(m.group(2)[:int(m.group(1))], [])
            continue
        if re.match(r"^[0-9a-f]+ <", line):
            cur = None
            continue
        if cur is None:
            continue
        r = re.match(r"^\s+[0-9a-f]+:\s+R_X86_64_\w+\s+(\S+?)(?:[-+]0x[0-9a-f]+)?$", line)
        if r:
            if cur:
                cur[-1] = (cur[-1][0], r.group(1), cur[-1][2])
            continue
        i = re.match(r"^\s+([0-9a-f]+):\s+(.*)$", line)
        if i:
            ins = re.sub(r"\s+", " ", i.group(2).strip())
            if ins and not re.match(r"(nop|int3|data16)\b", ins):
                cur.append((ins, None, int(i.group(1), 16)))
    return fns


def cold_names(ll):
    """symbol -> whether the IR marks it cold"""
    text = open(ll).read()
    groups = {m.group(1): m.group(2) for m in re.finditer(r"^attributes #(\d+) = \{([^}]*)\}", text, re.M)}
    cold = {}
    for m in re.finditer(r"^(?:declare|define)\b[^@\n]*@(\"[^\"]+\"|[\w.$]+)\([^\n]*?#(\d+)", text, re.M):
        cold[m.group(1).strip('"')] = bool(re.search(r"(^|\s)cold(\s|$)", groups.get(m.group(2), "")))
    return cold


def is_os_call(ins, ref):
    return bool(OS_CALL.match(ins)) or ref == OS_FN


def hot_path(fn, is_cold):
    """The fewest instructions from the entry to a `ret` that pass the os
    call and reach nothing cold: the path of a call that succeeds at once.
    None when there is no such path."""
    at = {addr: k for k, (_, _, addr) in enumerate(fn)}
    best = {}
    todo = [(0, 0, False)]          # (instructions so far, index, os call passed)
    while todo:
        todo.sort()
        cost, k, passed = todo.pop(0)
        if k >= len(fn) or best.get((k, passed), 1 << 30) <= cost:
            continue
        best[(k, passed)] = cost
        ins, ref, _ = fn[k]
        cost += 1
        if is_os_call(ins, ref):
            passed = True
        elif ref and re.match(r"(call|jmp)\b", ins):
            if is_cold(ref):
                continue
        if ins.startswith("ret"):
            if passed:
                return cost
            continue
        m = re.match(r"(j\w+) 0x([0-9a-f]+)\b", ins)
        if m and not ref:
            t = at.get(int(m.group(2), 16))
            if t is not None:
                todo.append((cost, t, passed))
            if m.group(1) == "jmp":
                continue
        todo.append((cost, k + 1, passed))
    return None


def tests_once(fn):
    """after the os call, only moves, then one compare or test and a branch"""
    k = next((k for k, (ins, ref, _) in enumerate(fn) if is_os_call(ins, ref)), None)
    if k is None:
        return False
    k += 1
    while k < len(fn) and fn[k][0].startswith("mov"):
        k += 1
    return k + 1 < len(fn) and bool(re.match(r"(cmp|test) ", fn[k][0])) and bool(re.match(r"j(?!mp)\w+ ", fn[k + 1][0]))


def main():
    objdump, obj, ll = sys.argv[1:4]
    fns = functions(objdump, obj)
    cold = cold_names(ll)
    is_cold = lambda ref: cold.get(ref, False)
    bad = False
    for op, budget in BUDGET.items():
        s, o = fns.get("sys_" + op), fns.get("os_" + op)
        if s is None or o is None:
            print(f"{op}: wrapper missing  FAIL")
            bad = True
            continue
        hs, ho = hot_path(s, is_cold), hot_path(o, is_cold)
        others = sorted({ref for ins, ref, _ in s if ref and ref != OS_FN and re.match(r"(call|jmp)\b", ins) and not is_cold(ref)})
        once = tests_once(s)
        if hs is None or ho is None:
            print(f"{op}: no path from the os call to a return  FAIL")
            bad = True
            continue
        ok = hs - ho <= budget and once and not others
        print(f"{op}: hot path sys {hs} os {ho} delta {hs - ho} (budget {budget}), "
              f"result tested {'once' if once else 'NOT right after the call'}, "
              f"{'calls only cold code' if not others else 'calls non-cold ' + ' '.join(others)}"
              f"{'' if ok else '  FAIL'}")
        bad |= not ok
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
