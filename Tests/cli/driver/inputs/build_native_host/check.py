"""build.py passes --native only on a Linux host: the driver answers U017E elsewhere.

    check.py <repo root>
"""
import importlib.util
import sys
from pathlib import Path

root = Path(sys.argv[1])
spec = importlib.util.spec_from_file_location("build_under_test", root / "build.py")
build = importlib.util.module_from_spec(spec)
sys.argv = [str(root / "build.py")]
spec.loader.exec_module(build)

for os_ in ("linux", "macos", "windows"):
    print(os_, build.use_native(os_, False, False, None))
print("linux --no-native", build.use_native("linux", True, False, None))
print("linux host sysroot", build.use_native("linux", False, True, None))
print("linux cross", build.use_native("linux", False, False, "aarch64-linux-musl"))
