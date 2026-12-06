#!/usr/bin/env python3
"""Check that no public path under Lib/os is deeper than os::<module>::<name>.

A module directory (Lib/os/<m>/module.k) re-exports each of its files with
`priv import self::<f>` and `pub import self::<f>::*`: the glob lifts the
file's names into <m>, and the private import keeps `os::<m>::<f>` from
naming the file. A bare `pub import self::<f>` would make <f> a public
member of <m> and every name in it three segments deep.

    python3 Scripts/check_os_depth.py [Lib/os]
"""

import os
import re
import sys

root = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), "..", "Lib", "os")
bad = []
for d in sorted(os.listdir(root)):
    mod = os.path.join(root, d, "module.k")
    if not os.path.isfile(mod):
        continue
    text = open(mod).read()
    for m in re.finditer(r"^\s*(pub|prot|priv)?\s*import\s+self::(\w+)(::\*)?\s*$", text, re.M):
        vis, name, glob = m.groups()
        if vis == "pub" and not glob:
            bad.append("%s: `pub import self::%s` exposes %s::%s" % (mod, name, d, name))
    for name in set(re.findall(r"^\s*pub import self::(\w+)::\*\s*$", text, re.M)):
        if not re.search(r"^\s*priv import self::%s\s*$" % name, text, re.M):
            bad.append("%s: `pub import self::%s::*` has no `priv import self::%s`" % (mod, name, name))
    for f in os.listdir(os.path.join(root, d)):
        p = os.path.join(root, d, f)
        if os.path.isdir(p):
            bad.append("%s: nested directory %s is a path deeper than os::%s" % (root, p, d))

for b in bad:
    print(b)
print("os depth: %s" % ("FAIL" if bad else "ok"))
sys.exit(1 if bad else 0)
