"""Asks Scripts/release.py dist which cross LLVM trees it refuses, on fake trees.

    check.py <repo root> <scratch dir>

A fake <scratch>/<target> holds only the PREBUILT file of an unpacked archive,
which names the fork commit.
"""
import sys
from pathlib import Path

root, scratch = Path(sys.argv[1]).resolve(), Path(sys.argv[2])
sys.path[:0] = [str(root), str(root / "Scripts")]
import build  # noqa: E402
from release import dist  # noqa: E402

OLD = "8f7e268535dd8e82207b41a07a7fb685e7a79e1b"
PIN = "a47beecca7198bb65cc363bb2e674fdc68bd42ce"
for target, commit in (("x86_64-linux-musl", PIN), ("i686-windows-gnu", OLD)):
    (scratch / target).mkdir(parents=True)
    (scratch / target / "PREBUILT").write_text(f"llvm {commit}\n")

build.pinned_llvm_commit = lambda: PIN
print("at the pin:", repr(dist.stale_llvm(["x86_64-linux-musl"], scratch)))
print("one behind:", repr(dist.stale_llvm(["x86_64-linux-musl", "i686-windows-gnu"], scratch)))
print("two:", repr(dist.stale_llvm(["i686-windows-gnu", "riscv64-linux-musl"], scratch)))
build.pinned_llvm_commit = lambda: ""
print("no pin:", repr(dist.stale_llvm(["x86_64-linux-musl"], scratch)))
