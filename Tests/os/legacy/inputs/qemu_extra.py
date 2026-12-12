#!/usr/bin/env python3
"""Runs qemu_kernel.py with more QEMU arguments than it takes.

    qemu_extra.py '<qemu args>' <qemu_kernel.py arguments>...

qemu_kernel.py passes only -smp, -cpu and a few machine options. This puts a script named
qemu-system-i386 and one named qemu-system-x86_64 first on PATH, each running the real binary with
<qemu args> (split like a shell line) after qemu_kernel.py's own, so a test can add what the options
cannot say: a core of another CPU model than the boot core's, or a topology.
"""

import os
import shlex
import shutil
import subprocess
import sys
import tempfile


def main(argv):
    extra = shlex.join(shlex.split(argv[1]))
    with tempfile.TemporaryDirectory() as d:
        for name in ("qemu-system-i386", "qemu-system-x86_64"):
            real = shutil.which(name)
            if real:
                path = os.path.join(d, name)
                with open(path, "w") as f:
                    f.write('#!/bin/sh\nexec %s "$@" %s\n' % (shlex.quote(real), extra))
                os.chmod(path, 0o755)
        env = dict(os.environ, PATH=d + os.pathsep + os.environ.get("PATH", ""))
        here = os.path.dirname(os.path.abspath(__file__))
        return subprocess.call([sys.executable, os.path.join(here, "qemu_kernel.py")] + argv[2:], env=env)


sys.exit(main(sys.argv))
