#!/usr/bin/env python3
"""Fails when a `#line N "<this header>"` directive does not name the physical
line that follows it (N == its own line + 1), the invariant of a #line header
whose invented lines are attributed to the header itself."""
import re
import sys

path = sys.argv[1]
bad = 0
seen = 0
with open(path) as f:
    for no, line in enumerate(f, 1):
        m = re.match(r'#line (\d+) "(.*)"$', line.rstrip("\n"))
        if not m or not m.group(2).endswith(path.split("/")[-1]):
            continue
        seen += 1
        if int(m.group(1)) != no + 1:
            print(f"{path}:{no}: #line {m.group(1)} should be {no + 1}")
            bad += 1
if seen == 0:
    print(f"{path}: no #line names the header itself")
    bad += 1
sys.exit(1 if bad else 0)
