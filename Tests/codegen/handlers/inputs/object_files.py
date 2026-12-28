"""Object files that no LLVM tool beside the compiler writes.

    object_files.py endless-symbols OUT IN

The little-endian ELF64 object IN, whose symbol table says it is 2^63 bytes long.

    object_files.py endless-exports OUT IN

The PE32+ library IN, whose export table counts 2^31 - 1 names and as many
functions, and gives the first name an ordinal far past the functions it has.

    object_files.py universal OUT ARCH:FILE...

The universal Mach-O file whose slice for each ARCH (arm64, x86_64) is FILE.

    object_files.py damaged-libraries OUT IN offset|size|string

The bitcode object IN of one module, whose list of libraries starts past the end
of its symbol table, or has 2^32 - 1 entries, or whose first entry is a string
past the end of the strings.
"""

import struct
import sys

SHT_SYMTAB = 2
FAT_MAGIC = 0xCAFEBABE
# cputype, cpusubtype
ARCHS = {"arm64": (0x0100000C, 0), "x86_64": (0x01000007, 3)}
SLICE_ALIGN = 14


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


def endless_exports(out, src):
    with open(src, "rb") as f:
        data = bytearray(f.read())
    pe, = struct.unpack_from("<I", data, 0x3C)
    sections, = struct.unpack_from("<H", data, pe + 6)
    optional, = struct.unpack_from("<H", data, pe + 20)

    def offset(rva):
        for s in range(pe + 24 + optional, pe + 24 + optional + 40 * sections, 40):
            size, start, raw, at = struct.unpack_from("<IIII", data, s + 8)
            if start <= rva < start + max(size, raw):
                return at + rva - start
        raise ValueError("%s: no section holds %#x" % (src, rva))

    table = offset(struct.unpack_from("<I", data, pe + 24 + 112)[0])
    # NumberOfFunctions, NumberOfNames
    struct.pack_into("<II", data, table + 20, 0x7FFFFFFF, 0x7FFFFFFF)
    struct.pack_into("<H", data, offset(struct.unpack_from("<I", data, table + 36)[0]), 0x7777)
    with open(out, "wb") as f:
        f.write(data)


def universal(out, *slices):
    header = struct.pack(">II", FAT_MAGIC, len(slices))
    size = 1 << SLICE_ALIGN
    body = b""
    for s in slices:
        arch, path = s.split(":", 1)
        with open(path, "rb") as f:
            data = f.read()
        header += struct.pack(">IIIII", *ARCHS[arch], size + len(body), len(data), SLICE_ALIGN)
        body += data + bytes(-len(data) % size)
    with open(out, "wb") as f:
        f.write(header.ljust(size, b"\0") + body)


def damaged_libraries(out, src, how):
    with open(src, "rb") as f:
        data = bytearray(f.read())
    # irsymtab::storage::Header: version 4, the producer, then the one module,
    # right behind the header; the list of libraries is its last field
    tables = [t for t in range(0, len(data) - 76, 4)
              if struct.unpack_from("<I", data, t)[0] == 4
              and struct.unpack_from("<II", data, t + 12) == (76, 1)]
    assert len(tables) == 1, "%s: %d symbol tables" % (src, len(tables))
    table = tables[0]
    offset, size = struct.unpack_from("<II", data, table + 68)
    assert size, "%s: names no library" % src
    at, entry = {"offset": (table + 68, (0x70000000, size)),
                 "size": (table + 68, (offset, 0xFFFFFFFF)),
                 "string": (table + offset, (0x70000000, 8))}[how]
    struct.pack_into("<II", data, at, *entry)
    with open(out, "wb") as f:
        f.write(data)


{"damaged-libraries": damaged_libraries, "endless-exports": endless_exports,
 "endless-symbols": endless_symbols, "universal": universal}[sys.argv[1]](*sys.argv[2:])
