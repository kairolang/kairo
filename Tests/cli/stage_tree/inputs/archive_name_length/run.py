"""Writes recipe tables for many targets into a tree, archives it, then archives trees whose
longest name is at the limit and above it."""
import sys
import tomllib
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, sys.argv[1])
from release import package as p  # noqa: E402
from sysroot import runtimes_recipe as r  # noqa: E402

ARCHES = ("aarch64 armv6 armv7 i686 loongarch64 mips mips64 mips64el mipsel powerpc powerpc64 "
          "powerpc64le riscv32 riscv64 s390x x32 x86_64").split()
HEADER = "include/c++/v1/module.modulemap"


def recipes(out):
    none = {"compiles": {}, "archives": {}, "objects": {}}
    results = {}
    for fam, arches in (("musl", ARCHES), ("glibc", ARCHES[1:]), ("glibc2", ARCHES[2:]), ("mingw", ARCHES[-2:])):
        for a in arches:
            t = SimpleNamespace(name=f"{a}-{fam}", family=fam.rstrip("2"), arch=a, cc_triple=a)
            results[t.name] = (t, {"runtimes": {rt: none for rt in r.RUNTIMES}, "headers": {},
                                   "build_files": {HEADER: ("gen", fam.encode())}})
    r.write_all(results, out, None)
    keys = set()
    for name in results:
        with open(out / "targets" / f"{name}.toml", "rb") as f:
            key = tomllib.load(f)["build"]
        text = (out / "build" / key / HEADER).read_text()
        assert name.endswith("-" + text) and (out / "build" / f"{key}.toml").is_file(), name
        keys.add(key)
    for key in sorted(keys):
        print("key", key)


def archive(work, triple, sizes):
    top = work / f"names-{max(sizes)}"
    top.mkdir(exist_ok=True)
    for n in sizes:
        (top / ("n" * (n - len(top.name) - 1))).write_text("x\n")
    try:
        p.archive(top, triple, work)
        print("archived", max(sizes))
    except SystemExit:
        print("refused", max(sizes))


# the zip writer starts worker processes, which import this file again
if __name__ == "__main__":
    work = Path(sys.argv[2])
    top = work / "kairo-0.0.0-x86_64-windows-gnu"
    recipes(top / "share" / "kairo" / "sysroot" / "runtimes-recipe")
    p.archive(top, "x86_64-windows-gnu", work)
    print("recipes archived")
    for triple in ("x86_64-windows-gnu", "x86_64-linux-musl"):
        archive(work, triple, [185])
        archive(work, triple, [100, 186, 187, 188, 189])
