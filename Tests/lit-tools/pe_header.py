#!/usr/bin/env python3
"""Print the PE header fields a UEFI image is judged by: `machine=0x8664 format=PE32+ subsystem=10`.

llvm-objdump names neither the RISC-V nor the LoongArch machine of a PE file, so the tests read the numbers."""

import struct
import sys

d = open(sys.argv[1], "rb").read()
pe = struct.unpack_from("<I", d, 0x3C)[0]
assert d[:2] == b"MZ" and d[pe:pe + 4] == b"PE\0\0", "not a PE image"
machine, = struct.unpack_from("<H", d, pe + 4)
magic, = struct.unpack_from("<H", d, pe + 24)
subsystem, = struct.unpack_from("<H", d, pe + 24 + 68)
print(f"machine={machine:#06x} format={ {0x10b: 'PE32', 0x20b: 'PE32+'}.get(magic, hex(magic)) } subsystem={subsystem}")
