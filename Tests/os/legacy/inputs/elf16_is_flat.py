"""elf16_is_flat.py <elf> <flat>: whether the loaded bytes of the 16-bit ELF are
the raw image: each PT_LOAD's file bytes at its load address, from the entry on."""

import struct
import sys

elf = open(sys.argv[1], "rb").read()
flat = open(sys.argv[2], "rb").read()
entry, phoff = struct.unpack_from("<II", elf, 24)
size, count = struct.unpack_from("<HH", elf, 42)
image = bytearray(len(flat))
for i in range(count):
    kind, offset, _, load, filesz = struct.unpack_from("<5I", elf, phoff + i * size)
    if kind == 1 and filesz:
        at = load - entry
        if at < 0 or at + filesz > len(flat):
            sys.exit("a segment of %d bytes at %#x lies outside the image" % (filesz, load))
        image[at : at + filesz] = elf[offset : offset + filesz]
print("entry %#x, the image's bytes: %s" % (entry, bytes(image) == flat))
