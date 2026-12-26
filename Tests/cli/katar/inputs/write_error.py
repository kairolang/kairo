"""A write that fails part way is reported and leaves no part of a file behind.

Usage: write_error.py <ktextract> <workdir>

The file size limit makes the write fail: SIGXFSZ is ignored, so the OS
answers with an error instead of killing the process.
"""
import os
import resource
import shutil
import signal
import subprocess
import sys


def limit():
    signal.signal(signal.SIGXFSZ, signal.SIG_IGN)
    resource.setrlimit(resource.RLIMIT_FSIZE, (4096, 4096))


def main():
    tool, work = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
    shutil.rmtree(work, ignore_errors=True)
    os.makedirs(work)
    blob = b"x" * 65536
    data = blob + b"\n"
    arc = os.path.join(work, "a.ktar")
    with open(arc, "wb") as f:
        f.write(data + b"3\nbig0\n%d\n1\n%d\n" % (len(blob), len(data)))
    # into a new destination, then over an existing file
    for dest, old in (("dest", None), ("kept", "orig")):
        dest = os.path.join(work, dest)
        if old:
            os.makedirs(dest)
            with open(os.path.join(dest, "big"), "w") as f:
                f.write(old)
        p = subprocess.run([tool, arc, dest], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, preexec_fn=limit)
        print("exit %d" % p.returncode)
        sys.stdout.write(p.stdout)
        left = sorted(os.listdir(dest))
        print("left: %s" % left)
        for name in left:
            with open(os.path.join(dest, name)) as f:
                print("%s holds %r" % (name, f.read(8)))
    return 0


sys.exit(main())
