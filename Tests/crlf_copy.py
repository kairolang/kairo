#!/usr/bin/env python3
"""Copy files or a directory tree with every line break made CRLF.

    crlf_copy.py <src> <dst>

A Windows checkout (git's core.autocrlf) gives the compiler CRLF sources,
and a test that pins behaviour on them makes its own copy here instead of
committing CRLF files, which a checkout may convert either way. A file
that is not UTF-8 text is copied unchanged.
"""
import os
import shutil
import sys


def _copy(src, dst):
    with open(src, "rb") as f:
        data = f.read()
    try:
        data.decode("utf-8")
    except UnicodeDecodeError:
        shutil.copyfile(src, dst)
        return
    data = data.replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")
    with open(dst, "wb") as f:
        f.write(data)


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    src, dst = sys.argv[1], sys.argv[2]
    if os.path.isdir(src):
        for root, _, files in os.walk(src):
            out = os.path.join(dst, os.path.relpath(root, src))
            os.makedirs(out, exist_ok=True)
            for name in files:
                _copy(os.path.join(root, name), os.path.join(out, name))
    else:
        parent = os.path.dirname(dst)
        if parent:
            os.makedirs(parent, exist_ok=True)
        _copy(src, dst)


if __name__ == "__main__":
    main()
