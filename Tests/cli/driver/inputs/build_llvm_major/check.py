"""build.py llvm_major on a checkout with and without a host LLVM.

    check.py <repo root> <scratch dir>
"""
import importlib.util
import sys
from pathlib import Path

root, scratch = Path(sys.argv[1]), Path(sys.argv[2])
spec = importlib.util.spec_from_file_location("build_under_test", root / "build.py")
build = importlib.util.module_from_spec(spec)
sys.argv = [str(root / "build.py")]
spec.loader.exec_module(build)

print("missing:", build.llvm_major(scratch / "no-llvm"))
cfg = scratch / "llvm" / "include" / "llvm" / "Config"
cfg.mkdir(parents=True, exist_ok=True)
(cfg / "llvm-config.h").write_text("#define LLVM_VERSION_MAJOR 23\n")
print("present:", build.llvm_major(scratch / "llvm"))
