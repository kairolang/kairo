#!/usr/bin/env python3
"""Boots a Multiboot kernel with QEMU's -kernel under SeaBIOS and prints its serial output.

    qemu_kernel.py <kernel.elf> [--until TEXT] [--timeout S] [--send MARK KEYS]... [--initrd FILE] [--smp N]
                   [--cpu MODEL] [--memory MB] [--machine OPTS] [--x86_64]

QEMU loads a 32-bit ELF with a Multiboot header itself (--image=multiboot2 carries one), after
SeaBIOS, and enters it in protected mode with the memory map its loader collected from the BIOS.
The first serial port is stdout (-nographic). The run ends when the machine powers off, when TEXT
has appeared, or after the timeout (60 s; exit 1). Only what follows SeaBIOS's "Booting from ROM.."
line is printed, with carriage returns dropped. The QEMU binary is qemu-system-i386 or, without
it, qemu-system-x86_64 (exit 2 when neither is installed); --x86_64 asks for qemu-system-x86_64, which a
kernel that enters long mode needs. --initrd hands FILE to the kernel as its first Multiboot module; --smp and
--cpu go to QEMU as they are; --machine OPTS adds QEMU machine options to the pc machine
(pit=off, hpet=off, acpi=off); --memory replaces the 128 MiB of RAM; --send MARK KEYS types on the
serial port (serial_keys.py).
"""

import shutil
import os
import subprocess
import sys
import threading

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "lit-tools"))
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
        elif a in ("--initrd", "--smp", "--cpu"):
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

    p = subprocess.Popen(
        [qemu, "-nographic", "-no-reboot", "-net", "none", "-m", memory, "-kernel", kernel] + extra,
        stdin=subprocess.PIPE if sends else subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    timer = threading.Timer(timeout, p.kill)
    timer.start()
    out = bytearray()
    found = until is None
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
    timed_out = not timer.is_alive()
    timer.cancel()
    p.wait()
    text = bytes(out).replace(b"\r", b"")
    mark = b"Booting from ROM.."
    if mark in text:
        text = text.split(mark, 1)[1]
    sys.stdout.write(text.decode("latin-1"))
    sys.stdout.write("\n")
    if timed_out or not found:
        sys.exit("qemu_kernel: timed out after %g s" % timeout)


main(sys.argv)
