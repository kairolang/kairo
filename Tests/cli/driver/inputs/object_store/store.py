#!/usr/bin/env python3
"""File chores of the object store tests, the same on every host (no GNU-only
cp or find flags, no wc padding, no symlink privilege needed on Windows).

    store.py clone <kairo_bin> <tree>       a copy of the compiler that is another build
    store.py count <glob> <n>               exactly n paths match
    store.py tally <glob> <file>            the first call writes how many paths
                                            match to file, a later one fails when
                                            another number matches
    store.py age <days> <glob>              set each match's mtime days back
    store.py newer <days> <glob>            every match is younger than days (and one matches)
    store.py damage <glob>                  overwrite one byte of each match's object code
    store.py snapshot <dir> <out>           every file under dir, size and mtime, to out
    store.py same <dir> <snapshot>          dir still is what snapshot recorded

Globs are Python's (quote them in a RUN line so the shell leaves them alone).
"""
import glob
import os
import shutil
import struct
import subprocess
import sys
import time

TAG = b"kairo-build-id:"


def die(msg):
    sys.stderr.write("store.py: " + msg + "\n")
    sys.exit(1)


def link_or_copy(src, dst):
    try:
        os.symlink(src, dst, target_is_directory=os.path.isdir(src))
    except OSError:
        if os.path.isdir(src):
            shutil.copytree(src, dst)
        else:
            shutil.copy2(src, dst)


def clone(kairo, tree):
    """<tree>/bin holds the compiler's siblings and <tree> the directories
    beside its bin/, so the copy finds its toolchain as the original does.
    The copy's build id (the tagged hex the build embeds) has its first digit
    changed: the same code, another build. A compiler with no id is keyed by
    its own content, and one byte appended changes that."""
    kairo = os.path.abspath(kairo)
    bindir = os.path.dirname(kairo)
    top = os.path.dirname(bindir)
    os.makedirs(os.path.join(tree, "bin"))
    for name in os.listdir(bindir):
        if os.path.join(bindir, name) != kairo:
            link_or_copy(os.path.join(bindir, name), os.path.join(tree, "bin", name))
    for name in os.listdir(top):
        if name != "bin":
            link_or_copy(os.path.join(top, name), os.path.join(tree, name))
    with open(kairo, "rb") as f:
        data = bytearray(f.read())
    at = data.find(TAG)
    if at < 0:
        data += b"x"
    while at >= 0:
        d = at + len(TAG)
        data[d] = ord("1") if data[d] != ord("1") else ord("2")
        at = data.find(TAG, d)
    dst = os.path.join(tree, "bin", os.path.basename(kairo))
    with open(dst, "wb") as f:
        f.write(data)
    shutil.copymode(kairo, dst)
    if sys.platform == "darwin":
        # an edited Mach-O no longer matches its ad hoc signature
        subprocess.run(["codesign", "-f", "-s", "-", dst], check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def matches(pattern):
    return sorted(glob.glob(pattern, recursive=True))


def text_range(data):
    """(offset, size) of an ELF object's .text, or None."""
    if data[:4] != b"\x7fELF" or data[4] != 2:
        return None
    e = "<" if data[5] == 1 else ">"
    shoff, = struct.unpack_from(e + "Q", data, 0x28)
    shentsize, shnum, shstrndx = struct.unpack_from(e + "HHH", data, 0x3A)
    def sec(i):
        b = shoff + i * shentsize
        name, = struct.unpack_from(e + "I", data, b)
        off, size = struct.unpack_from(e + "QQ", data, b + 0x18)
        return name, off, size
    _, stroff, _ = sec(shstrndx)
    for i in range(shnum):
        name, off, size = sec(i)
        end = data.index(b"\0", stroff + name)
        if data[stroff + name:end] == b".text" and size > 0:
            return off, size
    return None


def damage(pattern):
    """One byte of each match changed in place, its size kept: inside .text
    where the file is an ELF object (its section table and record stay
    whole), else in its middle."""
    paths = matches(pattern)
    if not paths:
        die(f"nothing matches {pattern}")
    for p in paths:
        with open(p, "rb") as f:
            data = bytearray(f.read())
        r = text_range(data)
        at = r[0] + r[1] // 2 if r else len(data) // 2
        data[at] ^= 0xFF
        with open(p, "wb") as f:
            f.write(data)


def listing(root):
    out = []
    for dirpath, _, files in os.walk(root):
        for f in files:
            p = os.path.join(dirpath, f)
            st = os.stat(p)
            out.append(f"{os.path.relpath(p, root)} {st.st_size} {st.st_mtime_ns}")
    return sorted(out)


def main(argv):
    if len(argv) < 2:
        die(__doc__)
    cmd, args = argv[1], argv[2:]
    if cmd == "clone" and len(args) == 2:
        clone(*args)
    elif cmd == "count" and len(args) == 2:
        n = len(matches(args[0]))
        if n != int(args[1]):
            die(f"{n} paths match {args[0]}, not {args[1]}")
    elif cmd == "tally" and len(args) == 2:
        n = len(matches(args[0]))
        if not os.path.exists(args[1]):
            with open(args[1], "w") as f:
                f.write(str(n))
        else:
            with open(args[1]) as f:
                was = int(f.read())
            if n != was:
                die(f"{n} paths match {args[0]}, {was} did before")
    elif cmd == "age" and len(args) == 2:
        t = time.time() - float(args[0]) * 86400
        paths = matches(args[1])
        if not paths:
            die(f"nothing matches {args[1]}")
        for p in paths:
            os.utime(p, (t, t))
    elif cmd == "newer" and len(args) == 2:
        limit = time.time() - float(args[0]) * 86400
        paths = matches(args[1])
        if not paths:
            die(f"nothing matches {args[1]}")
        old = [p for p in paths if os.stat(p).st_mtime < limit]
        if old:
            die(f"{len(old)} of {len(paths)} older than {args[0]} days, first {old[0]}")
    elif cmd == "damage" and len(args) == 1:
        damage(args[0])
    elif cmd == "snapshot" and len(args) == 2:
        with open(args[1], "w") as f:
            f.write("\n".join(listing(args[0])))
    elif cmd == "same" and len(args) == 2:
        with open(args[1]) as f:
            want = f.read().split("\n") if os.path.getsize(args[1]) else []
        have = listing(args[0])
        if have != want:
            gone = sorted(set(want) - set(have))
            new = sorted(set(have) - set(want))
            die(f"{args[0]} changed: {len(gone)} gone or retimed (first {gone[:1]}), "
                f"{len(new)} new or retimed (first {new[:1]})")
    else:
        die(__doc__)


if __name__ == "__main__":
    main(sys.argv)
