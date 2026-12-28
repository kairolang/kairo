# Prints, for each file given, what it says of the Kairo ABI it was built for:
# the ABI note's records by kind, the numbers they name and the facts beside each
# number (1 a .k's object, 2 a C++ object that includes one, 4 with an allocator
# record, 8 compiled for an oom handler or with no builtins, 16 of a header
# --emit-headers wrote), and the object cache's records with the `abi` line of
# each ("-" for a record with none). Counts bytes, so it reads a native object
# of any format; bitcode packs them at any bit offset and shows none.
import os
import re
import sys

for path in sys.argv[1:]:
    with open(path, "rb") as f:
        data = f.read()
    records = re.findall(rb"\x7fKABI([\x01-\x03])(.)(?=(.?))", data, re.S)
    kinds = [k[0] for k, _, _ in records]
    numbers = [str(n[0]) for k, n, _ in records if k == b"\x03"]
    facts = [str(p[0]) for k, _, p in records if k == b"\x03"]
    cache = re.findall(rb"kairo-cache-record\nschema \d+\n(?:abi (\d+)\n)?", data)
    print("%s: allocator records %d, number records %d [%s], facts [%s], cache records [%s]" % (
        os.path.basename(path), kinds.count(2), kinds.count(3), " ".join(numbers), " ".join(facts),
        " ".join(c.decode() or "-" for c in cache)))
