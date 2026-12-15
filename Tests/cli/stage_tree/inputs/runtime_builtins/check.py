"""Stages share/kairo/runtimes as a release does (package_release.stage_runtimes) and
reports whether every compiler-rt source the driver compiles into a runtime is in it.

    check.py <Scripts dir> <scratch dir>
"""
import sys
from pathlib import Path

sys.path.insert(0, sys.argv[1])
import package_release  # noqa: E402

dst = Path(sys.argv[2])
package_release.stage_runtimes(dst)
names = package_release.runtime_builtins_sources()
src = dst / "share" / "kairo" / "runtimes" / "compiler-rt" / "lib" / "builtins"
missing = [n for n in names if not (src / n).is_file()]
print(f"missing: {missing}")
# the soft-float family, one per kind, and the helpers they include
for n in ("adddf3.c", "mulsf3.c", "comparedf2.c", "truncdfsf2.c", "floatunsidf.c", "fp_mode.c", "floatdidf.c"):
    print(f"{n}: {n in names}")
for h in ("fp_lib.h", "fp_add_impl.inc", "fp_compare_impl.inc", "int_lib.h"):
    print(f"{h}: {(src / h).is_file()}")
