"""Scripts/stage_tree.py hard-links the LLVM build's tools into a debug tree.

    check.py <Scripts dir>

Prints what link_llvm decides and whether copy_file shares an inode with its
source, falls back to a copy when linking fails, and never writes through.
"""
import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, sys.argv[1])
os.environ.pop("KAIRO_STAGE_LINK", None)
import stage_tree  # noqa: E402

with tempfile.TemporaryDirectory() as td:
    td = Path(td)
    print("debug:", stage_tree.link_llvm(td / "debug", True))
    print("release:", stage_tree.link_llvm(td / "release", False))
    os.environ["KAIRO_STAGE_LINK"] = "0"
    print("debug forced off:", stage_tree.link_llvm(td / "debug", True))
    del os.environ["KAIRO_STAGE_LINK"]

    src = td / "clang"
    src.write_text("old")
    dst = td / "bin" / "clang"
    stage_tree.copy_file(src, dst, True)
    print("linked:", os.stat(src).st_ino == os.stat(dst).st_ino)

    real_link = os.link
    def no_link(a, b):
        raise OSError("cross-device")
    os.link = no_link
    other = td / "bin" / "lld"
    src2 = td / "lld"
    src2.write_text("x")
    stage_tree.copy_file(src2, other, True)
    os.link = real_link
    print("fallback copy:", os.stat(src2).st_ino != os.stat(other).st_ino, other.read_text())

    src.write_text("new")
    os.utime(src, (4102444800, 4102444800))
    stage_tree.copy_file(src, dst, True)
    print("restage:", dst.read_text(), os.stat(src).st_ino == os.stat(dst).st_ino)
