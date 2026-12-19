#!/usr/bin/env python3
"""check_shape.py with the budgets of a retry that is a tail jump.

    check_shape_tail.py <llvm-objdump> <shape.o> <shape.ll>

read, send and recv end their failure arm with `return <fn>_retry(...)`. With
the retry's result returned from that arm (ret-forward), the arm jumps to the
retry and nothing is kept across a call: each budget is the count measured on
x86-64 baseline, one more fails.
"""

import importlib.util
import os
import sys

_here = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("check_shape", os.path.join(_here, "check_shape.py"))
_shape = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_shape)

_shape.BUDGET = {**_shape.BUDGET, "read": 9, "send": 8, "recv": 11}

if __name__ == "__main__":
    sys.exit(_shape.main())
