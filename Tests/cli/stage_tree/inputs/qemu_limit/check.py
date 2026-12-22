"""Tests/lit-tools/qemu_limit.py with small host programs standing in for QEMU."""

import subprocess
import sys

sys.path.insert(0, sys.argv[1])
import qemu_limit  # noqa: E402


def case(name, code, seconds, wrap=()):
    r = qemu_limit.Run(list(wrap) + [sys.executable, "-c", code], seconds, stdout=subprocess.PIPE)
    out = r.p.stdout.read().decode()
    print("%s: %s | %s" % (name, r.finish(), out.strip()))


# a busy host must not reach the clock limit before the spinners have their processor time
qemu_limit.CLOCK_FACTOR = 100
case("spin", "print('a', flush=True)\nwhile True: pass", 2)
case("spin behind a wrapper", "while True: pass", 2, ["/bin/sh", "-c", 'exec "$@"', "sh"])
qemu_limit.CLOCK_FACTOR = 10
case("halt", "import time; print('b', flush=True); time.sleep(600)", 1)
case("ends", "print('c')", 2)
case("fails", "raise SystemExit(3)", 2)
