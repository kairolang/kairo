"""build.py derive_ship_target: no --target and no host LLVM takes the host's shipping target.

    check.py <repo root> <scratch dir>
"""
import importlib.util
import sys
from argparse import Namespace
from pathlib import Path

root, scratch = Path(sys.argv[1]), Path(sys.argv[2])
spec = importlib.util.spec_from_file_location("build_under_test", root / "build.py")
build = importlib.util.module_from_spec(spec)
sys.argv = [str(root / "build.py")]
spec.loader.exec_module(build)

build.ROOT = scratch
ship = build.cross_llvm.host_tree()
assert ship in build.CROSS, ship


def derive(**kw):
    a = Namespace(**{"target": None, "stale_llvm": None, "print_jobs": False, "print_command": False,
                     "emit_compile_json": False, **kw})
    build.derive_ship_target(a)
    return a.target, a.stale_llvm


print("no tree:", derive())
(scratch / "build" / "cross-llvm" / ship / "llvm" / "lib").mkdir(parents=True)
print("ship tree:", derive() == (ship, "use"))
print("explicit:", derive(target="aarch64-linux-musl") == ("aarch64-linux-musl", None))
(scratch / "build" / "llvm" / "include" / "llvm" / "Config").mkdir(parents=True)
(scratch / "build" / "llvm" / "include" / "llvm" / "Config" / "llvm-config.h").write_text("#define LLVM_VERSION_MAJOR 23\n")
print("host llvm:", derive())
