"""Rewrites a file that has extended attributes, and says whether it kept them.

Usage: keep_xattr.py <kfmt> <workdir>

The access list is the hard case: the directory gives every new file a list of
its own, so the file and a new one beside it have the same attribute names.
"""
import os
import shutil
import struct
import subprocess
import sys


def acl(uid):
    """The kernel's form of u::rw,u:<uid>:rw,g::r,m::rw,o::r"""
    none = 0xFFFFFFFF
    entries = [(1, 6, none), (2, 6, uid), (4, 4, none), (16, 6, none), (32, 4, none)]
    return struct.pack("<I", 2) + b"".join(struct.pack("<HHI", *e) for e in entries)


def case(what, tool, work, attrs):
    shutil.rmtree(work, ignore_errors=True)
    os.makedirs(work)
    path = os.path.join(work, "a.k")
    with open(path, "w") as f:
        f.write("fn a()   {\n}\n")
    try:
        for on_dir, name, value in attrs:
            os.setxattr(work if on_dir else path, name, value)
    except OSError:
        print("%s: unsupported by this file system" % what)
        return
    name = attrs[0][1]
    before = os.getxattr(path, name)
    subprocess.run([tool, "--write", path], check=True)
    with open(path) as f:
        text = f.read()
    after = os.getxattr(path, name) if name in os.listxattr(path) else None
    print("%s: %s, %s" % (what, "kept" if after == before else "lost",
                          "rewritten" if text.startswith("fn a() {") else "not rewritten"))
    print("left: %s" % sorted(os.listdir(work)))


tool, work = sys.argv[1], sys.argv[2]
case("note", tool, work, [(False, "user.note", b"mine")])
case("access list", tool, work, [
    (False, "system.posix_acl_access", acl(2)),
    (True, "system.posix_acl_default", acl(1)),
])
