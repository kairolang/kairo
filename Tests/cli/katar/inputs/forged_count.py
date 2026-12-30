"""An entry count that fits the file size yet not memory.

Usage: forged_count.py <ktextract> <workdir>

The table is a 64 MiB hole, so the first entry is already malformed. With the
address space capped, memory sized from the count would end the run.
"""
import os
import resource
import shutil
import subprocess
import sys


def limit():
    resource.setrlimit(resource.RLIMIT_AS, (1 << 30, 1 << 30))


def main():
    tool, work = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
    shutil.rmtree(work, ignore_errors=True)
    os.makedirs(work)
    arc = os.path.join(work, "a.ktar")
    with open(arc, "wb") as f:
        f.seek(64 << 20)
        f.write(b"\n60000000\n0\n")
    p = subprocess.run([tool, arc, os.path.join(work, "dest")], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, preexec_fn=limit)
    print("exit %d" % p.returncode)
    sys.stdout.write(p.stdout)
    os.remove(arc)
    return 0


sys.exit(main())
