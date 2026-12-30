#!/usr/bin/env python3
"""A stand-in for kcc: kcc_count_links.py --install KCC COUNT writes it to KCC.

It passes every call on to KCC-real, except the first one that reads libc++ headers from a
stage's work folder: it writes to COUNT how many files lie there and how many of them have a
second name (a hard link), and fails.
"""
import os
import re
import sys
from pathlib import Path

if sys.argv[1:2] == ["--install"]:
    kcc, count = Path(sys.argv[2]), sys.argv[3]
    kcc.write_text(f'#!/bin/sh\nexec "{sys.executable}" "{os.path.abspath(__file__)}" "{kcc}-real" "{count}" "$@"\n')
    kcc.chmod(0o755)
    sys.exit(0)

real, count, args = sys.argv[1], Path(sys.argv[2]), sys.argv[3:]
laid = re.search(r"(/[^ ]*/work/build/include/c\+\+/v1)", " ".join(args))
if not laid:
    os.execv(real, [real, *args])
files = [p for p in Path(laid[1]).rglob("*") if p.is_file()]
count.write_text(f"{len(files)} files, {sum(p.stat().st_nlink > 1 for p in files)} with a second name\n")
sys.exit("error: refused after the count")
