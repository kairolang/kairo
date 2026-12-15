"""Prints whether libc++abi of each family is configured to use __cxa_thread_atexit_impl,
and the glibc floor the runtimes are built against.
Usage: glibc_thread_atexit_def.py <Scripts dir>."""
import sys
sys.path.insert(0, sys.argv[1])
import ship_sysroot_inputs as ship

DEF = "LIBCXXABI_HAS_CXA_THREAD_ATEXIT_IMPL=OFF"
for fam in ("musl", "glibc"):
    rec = ship.load_recipe(ship.FAMILIES[fam])
    print(fam, "impl off" if DEF in rec["runtimes_cmake"]["cmake_defs"] else "impl on")
print("floor", ship.GLIBC_VERSIONS[0])
