#!/usr/bin/env python3
"""Boots an ELF on QEMU's virt board with -kernel and prints its serial output.

    qemu_virt.py <aarch64|riscv64> <kernel.elf> [--timeout S] [--smp N] [--machine OPTS]

aarch64 runs on a Cortex-A57 entered at EL1, riscv64 in S-mode under QEMU's default firmware
(OpenSBI), which jumps to the image at 0x80200000 and prints a banner first. The UART is
stdout (-nographic). The run ends when the machine powers off or after the timeout (60 s;
exit 1); the output is printed with carriage returns dropped, then QEMU's exit status is
printed as `status N` (the riscv64 test device passes the program's status to it). --smp N
gives the board N cores (one by default); --machine OPTS adds machine properties
(gic-version=3).
"""

import shutil
import subprocess
import sys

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
        else:
            sys.exit("qemu_virt: unknown argument " + a)
    cmd = MACHINE[arch]
    if not shutil.which(cmd[0]):
        sys.exit("qemu_virt: no " + cmd[0])
    try:
        p = subprocess.run(cmd + smp + ["-nographic", "-no-reboot", "-net", "none", "-m", "128", "-kernel", kernel],
                           stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           timeout=timeout)
    except subprocess.TimeoutExpired as e:
        sys.stdout.write((e.stdout or b"").replace(b"\r", b"").decode("latin-1"))
        sys.exit("qemu_virt: timed out after %g s" % timeout)
    sys.stdout.write(p.stdout.replace(b"\r", b"").decode("latin-1"))
    sys.stdout.write("\nstatus %d\n" % p.returncode)


main(sys.argv)
