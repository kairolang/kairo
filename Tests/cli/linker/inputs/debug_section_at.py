"""debug_section_at.py OBJECT over|past OUT: OBJECT, a 64-bit little-endian ELF file, with a section
table that gives .debug_info the whole file, or a range that ends past it."""
import struct
import sys

source, where, out = sys.argv[1:]
data = bytearray(open(source, "rb").read())
table = struct.unpack_from("<Q", data, 0x28)[0]
size, count, names = struct.unpack_from("<HHH", data, 0x3A)
strings = struct.unpack_from("<Q", data, table + names * size + 0x18)[0]
for at in range(table, table + count * size, size):
    name = strings + struct.unpack_from("<I", data, at)[0]
    if data[name:].startswith(b".debug_info\0"):
        struct.pack_into("<QQ", data, at + 0x18, 0, len(data) if where == "over" else 2 * len(data))
        break
else:
    sys.exit("no .debug_info")
open(out, "wb").write(data)
