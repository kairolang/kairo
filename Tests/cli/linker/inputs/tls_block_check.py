"""Reads `llvm-nm` output of a linked image on stdin and checks the main
thread's TLS block the link reserves against the template's bounds:
__kairo_tls_block is aligned to A = max(__kairo_tls_align, 16) and
__kairo_tls_block_end - __kairo_tls_block is round_up(memsz, A) + 2 * A + 32,
memsz = __kairo_tls_end - __kairo_tls_start. Prints one line to FileCheck."""

import sys

want = ("__kairo_tls_start", "__kairo_tls_end", "__kairo_tls_align",
        "__kairo_tls_block", "__kairo_tls_block_end")
sym = {}
for line in sys.stdin:
    parts = line.split()
    if len(parts) == 3 and parts[2] in want:
        sym[parts[2]] = int(parts[0], 16)

missing = [n for n in want if n not in sym]
if missing:
    print("tls block: missing " + " ".join(missing))
    sys.exit(0)

a = max(sym["__kairo_tls_align"], 16)
memsz = sym["__kairo_tls_end"] - sym["__kairo_tls_start"]
size = sym["__kairo_tls_block_end"] - sym["__kairo_tls_block"]
expect = (memsz + a - 1) // a * a + 2 * a + 32
aligned = sym["__kairo_tls_block"] % a == 0
print("tls block: %s %s" % ("size-ok" if size == expect else "size %d != %d" % (size, expect),
                            "aligned" if aligned else "misaligned"))
