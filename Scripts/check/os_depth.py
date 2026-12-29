"""Check the shape of Lib/os: os::<family>::<area>::<name> and no deeper.

Each family is a folder (Lib/os/<family>/) whose module.k holds only comments; each
area is one file beside it. A name is therefore four segments deep at most, which is
the depth the cap allows os (the cap is not enforced for os alone). The check fails on
  - a nested directory under a family (a fifth segment),
  - a family module.k with code in it,
  - a re-export (`pub import self::...`) in a family's files: a path would exist twice,
  - 500 files or more under Lib/os.

    python3 Scripts/check.py os-depth [Lib/os]
"""

import os
import re
import sys

from common import help_if_asked, ROOT


def main():
    help_if_asked(__doc__)
    root = sys.argv[1] if len(sys.argv) > 1 else str(ROOT / "Lib" / "os")
    bad = []
    count = 0
    for dirpath, dirs, files in os.walk(root):
        count += len(files)
        rel = os.path.relpath(dirpath, root)
        depth = 0 if rel == "." else rel.count(os.sep) + 1
        # include/ holds C headers, not modules: a folder there adds no path segment
        if depth >= 2 and not rel.startswith("include" + os.sep):
            bad.append("%s: nested directory: os::%s::<area> would be a fifth segment" % (dirpath, rel.replace(os.sep, "::")))
    for d in sorted(os.listdir(root)):
        fam = os.path.join(root, d)
        if not os.path.isdir(fam) or d == "include":
            continue
        mod = os.path.join(fam, "module.k")
        if not os.path.isfile(mod):
            bad.append("%s: a family needs a module.k" % fam)
        else:
            code = [l for l in open(mod).read().splitlines() if l.strip() and not l.lstrip().startswith("//")]
            if code:
                bad.append("%s: module.k must hold only comments (found: %s)" % (mod, code[0].strip()))
        for f in sorted(os.listdir(fam)):
            if f.endswith(".k") and f != "module.k":
                for m in re.finditer(r"^\s*pub\s+import\s+self::", open(os.path.join(fam, f)).read(), re.M):
                    bad.append("%s: `pub import self::` re-exports a second path" % os.path.join(fam, f))
    if count >= 500:
        bad.append("%s: %d files; the limit is under 500" % (root, count))
    for b in bad:
        print(b)
    print("os depth: %s" % ("FAIL" if bad else "ok"))
    return 1 if bad else 0
