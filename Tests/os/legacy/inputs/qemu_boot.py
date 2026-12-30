#!/usr/bin/env python3
"""Boots a disk image under QEMU's SeaBIOS and prints what the BIOS wrote to the screen.

    qemu_boot.py <qemu> <disk-out> <part>[@<lba>] ... [--until TEXT] [--timeout S] [--send MARK KEYS]...
                 [--smp N] [--cpu MODEL] [--rtc SPEC]

The disk is the parts laid at their sectors (the first at 0), padded to whole sectors.
QEMU runs with -nographic, where SeaBIOS copies int 10h output to the serial port, which
is stdout. The run ends when the machine powers off, when TEXT has appeared, or after the
timeout (--timeout, 60 s by default: qemu_limit.py; exit 1). Only what follows SeaBIOS's
"Booting from Hard Disk..." line is printed, with carriage returns dropped.

--send MARK KEYS types on the serial port, which SeaBIOS reads as the keyboard (serial_keys.py).
--smp, --cpu and --rtc (base=2027-03-04T05:06:07) go to QEMU as they are.
"""

import os
import subprocess
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "lit-tools"))
import qemu_limit  # noqa: E402
import serial_keys  # noqa: E402

SECTOR = 512

# SeaBIOS keeps the last character of its screen copy back until the next write or timer
# tick, so a boot sector that writes before that tick races the tick for the end of the
# "Booting from Hard Disk..." line: the serial output loses a character, or gets the
# line's end in the middle of the guest's text. This option ROM makes the BIOS's own read
# of the boot sector (int 13h, AH=2, to 07C0:0000) wait two ticks first, so the line is
# complete before the guest runs. It restores int 13h on that read. 16-bit code, entry at
# offset 3:
#     install: int 13h vector -> [int 66h vector]; int 13h vector = hook; retf
#     hook:    if ES:BX == 07C0:0000 { restore int 13h; sti; hlt until 40:6C has moved by 2 }
#              int 66h; retf 2
WAIT_ROM = bytes.fromhex(
    "55aa0131c08ed866a14c0066a39801c7064c001a008c0e4e"
    "00cb85db7529508cc03dc007587520601e31c08ed866a198"
    "0166a34c008b1e6c04fbf4a16c0429d883f80272f51f61cd"
    "66ca0200")


def main(argv):
    qemu, disk, rest = argv[1], argv[2], argv[3:]
    until, timeout, parts, sends, extra = None, 60.0, [], [], []
    while rest:
        a = rest.pop(0)
        if serial_keys.take(a, rest, sends):
            pass
        elif a == "--until":
            until = rest.pop(0).encode()
        elif a == "--timeout":
            timeout = float(rest.pop(0))
        elif a in ("--smp", "--cpu", "--rtc"):
            extra += ["-" + a[2:], rest.pop(0)]
        else:
            path, _, lba = a.partition("@")
            parts.append((path, int(lba or 0)))
    image = bytearray()
    for path, lba in parts:
        data = open(path, "rb").read()
        if len(image) > lba * SECTOR:
            sys.exit("qemu_boot: %s at sector %d overlaps the part before it" % (path, lba))
        image.extend(b"\0" * (lba * SECTOR - len(image)))
        image.extend(data)
    image.extend(b"\0" * (-len(image) % SECTOR))
    # a hard disk of less than one cylinder has no sector 2 in some geometries
    image.extend(b"\0" * max(0, 64 * SECTOR - len(image)))
    with open(disk, "wb") as f:
        f.write(image)
    rom = WAIT_ROM.ljust(511, b"\0")
    with open(disk + ".rom", "wb") as f:
        f.write(rom + bytes([-sum(rom) & 255]))

    limit = qemu_limit.Run(
        [qemu, "-nographic", "-no-reboot", "-net", "none", "-drive", "format=raw,file=" + disk,
         "-option-rom", disk + ".rom"] + extra, timeout,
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
    mark = b"Booting from Hard Disk..."
    if mark in text:
        text = text.split(mark, 1)[1]
    sys.stdout.write(text.decode("latin-1"))
    sys.stdout.write("\n")
    if not found and (stopped or until is not None):
        sys.exit("qemu_boot: " + (stopped or "the run ended without %r" % until.decode()))


main(sys.argv)
