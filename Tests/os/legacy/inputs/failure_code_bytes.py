"""failure_code_bytes.py <lld map> <limit>: the size of each function in the
image's code that serves a failure: what comes from the runtime's check_fail.o
and panic_sites.o, the hooks that register a site table, and the mutex the
tables take where a program has threads. Then the total against the limit."""

import re
import sys

ROW = re.compile(r"\s*[0-9a-f]+\s+[0-9a-f]+\s+([0-9a-f]+)\s+\d+ (.*)$")
PARTS = re.compile(r"(check_fail|panic_sites)\.o:\(|panic_sites_[cd]tor|pthread_mutex_(un)?lock\)")

path, limit = sys.argv[1], int(sys.argv[2])
total, in_code = 0, False
for line in open(path, encoding="utf-8"):
    row = ROW.match(line.rstrip("\n"))
    if not row:
        continue
    size, what = int(row[1], 16), row[2]
    if not what.startswith(" "):
        in_code = what.strip() == ".code16"
    elif in_code and re.match(r" {8}\S", what) and PARTS.search(what) and size:
        print(re.sub(r".*:\(\.text\.?(?:unlikely\.)?(.*)\)$", r"\1", what.strip()), size)
        total += size
print("total %d, limit %d: %s" % (total, limit, "fits" if total <= limit else "TOO BIG"))
