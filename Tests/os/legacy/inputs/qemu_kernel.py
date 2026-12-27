#!/usr/bin/env python3
"""Boots a Multiboot kernel with QEMU's -kernel under SeaBIOS and prints its serial output.

    qemu_kernel.py <kernel.elf> [--until TEXT] [--timeout S] [--send MARK KEYS]... [--initrd FILE] [--smp N]
                   [--cpu MODEL] [--rtc SPEC] [--memory MB] [--machine OPTS] [--append LINE] [--x86_64]

QEMU loads a 32-bit ELF with a Multiboot header itself (--image=multiboot2 carries one), after
SeaBIOS, and enters it in protected mode with the memory map its loader collected from the BIOS.
The first serial port is stdout (-nographic). The run ends when the machine powers off, when TEXT
has appeared, or after the timeout (--timeout, 60 s by default: qemu_limit.py; exit 1). Only
what follows SeaBIOS's "Booting from ROM.." line is printed, with carriage returns dropped. The QEMU binary is
qemu-system-i386 or, without it, qemu-system-x86_64 (exit 2 when neither is installed); --x86_64 asks for qemu-system-x86_64, which a
kernel that enters long mode needs. --initrd hands FILE to the kernel as its first Multiboot module; --smp,
--cpu and --rtc (base=2027-03-04T05:06:07) go to QEMU as they are, and so does --append, the kernel's command line; --machine OPTS adds QEMU machine options to the pc machine
(pit=off, hpet=off, acpi=off); --memory replaces the 128 MiB of RAM; --send MARK KEYS types on the
serial port (serial_keys.py).
"""

import shutil
import os
import subprocess
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "lit-tools"))
import qemu_limit  # noqa: E402
import serial_keys  # noqa: E402


def main(argv):
    kernel, rest = argv[1], argv[2:]
    until, timeout, sends, extra, long_mode, memory = None, 60.0, [], [], False, "128"
    while rest:
        a = rest.pop(0)
        if serial_keys.take(a, rest, sends):
            pass
        elif a == "--until":
            until = rest.pop(0).encode()
        elif a == "--timeout":
            timeout = float(rest.pop(0))
        elif a in ("--initrd", "--smp", "--cpu", "--append", "--rtc"):
            extra += ["-" + a[2:], rest.pop(0)]
        elif a == "--machine":
            extra += ["-machine", "pc," + rest.pop(0)]
        elif a == "--memory":
            memory = rest.pop(0)
        elif a == "--x86_64":
            long_mode = True
        else:
            sys.exit("qemu_kernel: unknown argument " + a)
    if long_mode:
        qemu = shutil.which("qemu-system-x86_64")
    else:
        qemu = shutil.which("qemu-system-i386") or shutil.which("qemu-system-x86_64")
    if not qemu:
        print("qemu_kernel: no qemu-system-i386 or qemu-system-x86_64", file=sys.stderr)
        sys.exit(2)

    limit = qemu_limit.Run(
        [qemu, "-nographic", "-no-reboot", "-net", "none", "-m", memory, "-kernel", kernel] + extra, timeout,
        stdin=subprocess.PIPE if sends else subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    p = limit.p
    out = bytearray()
    found = False
    while True:
        b = p.stdout.read(1)
        if not b:
            break
        out.extend(b)
        serial_keys.pump(p, out, sends)
        if until is not None and until in out:
            found = True
            p.kill()
            break
    stopped = limit.finish()
    text = bytes(out).replace(b"\r", b"")
    mark = b"Booting from ROM.."
    if mark in text:
        text = text.split(mark, 1)[1]
    sys.stdout.write(text.decode("latin-1"))
    sys.stdout.write("\n")
    if not found and (stopped or until is not None):
        sys.exit("qemu_kernel: " + (stopped or "the run ended without %r" % until.decode()))


main(sys.argv)
