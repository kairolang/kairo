#!/usr/bin/env python3
"""Run the compiler on an input that never ends, send it SIGSEGV, report the crash dump.

usage: segv.py <kairo>
The compiler blocks reading its source from stdin, which this script keeps open.
"""
import re
import signal
import subprocess
import sys
import time

p = subprocess.Popen(
    [sys.argv[1], "-x", "kairo", "-", "--type-check-only"],
    stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
time.sleep(1.0)
if p.poll() is not None:
    print("exited before the signal:", p.returncode)
    print(p.stderr.read())
    sys.exit(1)
p.send_signal(signal.SIGSEGV)
err = p.stderr.read()
p.wait()
print("signal:", -p.returncode if p.returncode < 0 else "none")
print("stack dump:", "yes" if "Stack dump" in err else "no")
print("frame:", "yes" if re.search(r"^\s*#0\s", err, re.M) else "none")
