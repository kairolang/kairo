"""Object files that no LLVM tool beside the compiler writes.

    object_files.py endless-symbols OUT IN

The little-endian ELF64 object IN, whose symbol table says it is 2^63 bytes long.
"""

import struct
import sys

SHT_SYMTAB = 2


def endless_symbols(out, src):
    with open(src, "rb") as f:
        data = bytearray(f.read())
    shoff, = struct.unpack_from("<Q", data, 0x28)
    shnum, = struct.unpack_from("<H", data, 0x3C)
    tables = [h for h in range(shoff, shoff + 64 * shnum, 64)
              if struct.unpack_from("<I", data, h + 4)[0] == SHT_SYMTAB]
    assert len(tables) == 1, "%s: %d symbol tables" % (src, len(tables))
    # a multiple of the 24-byte entry, as a reader may check
    struct.pack_into("<Q", data, tables[0] + 0x20, (1 << 63) // 24 * 24)
    with open(out, "wb") as f:
        f.write(data)


{"endless-symbols": endless_symbols}[sys.argv[1]](*sys.argv[2:])
