#!/usr/bin/env python3
"""User-space instructions per OsString::from_wide of a 64-unit name, by run.py's
measure (runs of n and 2n), against a budget per input:

    wide_cost.py <wide_prog exe> ascii=MAX mixed=MAX cjk=MAX

Prints one line per input and exits 1 when one is over.
"""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from run import instructions, per_op  # noqa: E402

N = 20000


def main():
    bad = False
    for b in sys.argv[2:]:
        what, most = b.split("=")
        c = per_op(lambda k: instructions(sys.argv[1], what, "sys", k, True), N)
        ok = round(c) <= int(most)
        print("%s: %s %s%s" % (what, "within" if ok else "over", most, "" if ok else "  FAIL (%.1f)" % c))
        bad |= not ok
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
