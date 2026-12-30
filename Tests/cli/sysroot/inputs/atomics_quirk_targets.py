"""Prints, per target of the runtimes recipe, whether the atomics-in-builtins-32 quirk applies.
Usage: atomics_quirk_targets.py <Scripts dir>."""
import sys
sys.path.insert(0, sys.argv[1])
from sysroot import runtimes_recipe as rr
from sysroot import inputs as ship

for t in rr.all_targets(ship):
    if t.family in ("musl", "glibc") and t.arch in ("i686", "armv6", "armv7", "powerpc", "x86_64", "aarch64"):
        print(t.name, "atomics" if any(q == "atomics-in-builtins-32" for q, _ in t.quirks) else "none")
