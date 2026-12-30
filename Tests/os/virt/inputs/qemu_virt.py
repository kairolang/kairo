#!/usr/bin/env python3
"""Boots an ELF on QEMU's virt board with -kernel and prints its serial output.

    qemu_virt.py <aarch64|riscv64> <kernel.elf> [--timeout S] [--smp N] [--machine OPTS] [--append LINE]

aarch64 runs on a Cortex-A57 entered at EL1, riscv64 in S-mode under QEMU's default firmware
(OpenSBI), which jumps to the image at 0x80200000 and prints a banner first. The UART is
stdout (-nographic). The run ends when the machine powers off or at the timeout (--timeout,
60 s by default: qemu_limit.py; exit 1); the output is printed with carriage returns dropped,
then QEMU's exit status is printed as `status N` (the riscv64 test device passes the program's
status to it). --smp N gives the board N cores (one by default); --machine OPTS adds machine
properties (gic-version=3); --append is the kernel's command line.
"""

import os
import shutil
import subprocess
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "lit-tools"))
import qemu_limit  # noqa: E402

MACHINE = {
    "aarch64": ["qemu-system-aarch64", "-M", "virt", "-cpu", "cortex-a57"],
    "riscv64": ["qemu-system-riscv64", "-M", "virt"],
}


def main(argv):
    arch, kernel, rest = argv[1], argv[2], argv[3:]
    timeout = 60.0
    smp = []
    while rest:
        a = rest.pop(0)
        if a == "--timeout":
            timeout = float(rest.pop(0))
        elif a == "--smp":
            smp += ["-smp", rest.pop(0)]
        elif a == "--machine":
            smp += ["-machine", rest.pop(0)]
        elif a == "--append":
            smp += ["-append", rest.pop(0)]
        else:
            sys.exit("qemu_virt: unknown argument " + a)
    cmd = MACHINE[arch]
    if not shutil.which(cmd[0]):
        sys.exit("qemu_virt: no " + cmd[0])
    limit = qemu_limit.Run(cmd + smp + ["-nographic", "-no-reboot", "-net", "none", "-m", "128", "-kernel", kernel],
                           timeout, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    out = limit.p.stdout.read()
    stopped = limit.finish()
    sys.stdout.write(out.replace(b"\r", b"").decode("latin-1"))
    if stopped:
        sys.exit("qemu_virt: " + stopped)
    sys.stdout.write("\nstatus %d\n" % limit.p.returncode)


main(sys.argv)
