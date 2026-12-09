#!/usr/bin/env python3
"""The cost of a call through `cpu` selection (SYSGEN-4 R3), in user-space
instructions per call, by run.py's measure (runs of n and 2n):

    dispatch_cost.py <folded exe> <dispatched exe>

Each program is Tests/sys/dispatch/lib/cost_prog.k: side `sys` calls the
dispatched function, side `direct` calls its v3 copy by name. Built at the
best level (folded), the dispatched call costs what the direct one does, or
less where it inlines. Built for the baseline (dispatched), it costs exactly
one more: the load of the slot, with the indirect call in place of the
direct one. Prints one line per program; exits 1 when either is over.
"""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from run import instructions, per_op  # noqa: E402

N = 2000000


def cost(exe, side):
    return per_op(lambda k: instructions(exe, "call", side, k, True), N)


def main():
    bad = False
    for name, exe, extra in (("folded", sys.argv[1], 0), ("dispatched", sys.argv[2], 1)):
        s, d = cost(exe, "sys"), cost(exe, "direct")
        ok = round(s) <= round(d) + extra
        print("%s: %s (sys %d, direct %d)" % (name, "within %+d" % extra if ok else "over", round(s), round(d)))
        bad |= not ok
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
