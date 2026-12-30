#!/usr/bin/env python3
"""program_paths.py: release/package.py refuses a packaged program that holds a home or mount path of
the build machine, and build.py maps those paths away in a build that ships."""
import contextlib, io, sys
from pathlib import Path

root, tmp = Path(sys.argv[1]).resolve(), Path(sys.argv[2])
sys.path[:0] = [str(root / "Scripts"), str(root)]
import build
from llvm import component_ld as cld
from release import package as pr

# built apart: no literal machine path in the tree
HOME, USERS, WIN = "/" + "home/bob", "/" + "Users/bob", "C:" + "\\Users\\bob"
MINGW = "/" + "home/runner/work/llvm-mingw/"
ELF, PE, MACHO = b"\x7fELF", b"MZ\x90\x00", b"\xcf\xfa\xed\xfe"


def refused(files: dict) -> str:
    dst = tmp / str(refused.n)
    refused.n += 1
    for name, data in files.items():
        f = dst / name
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_bytes(data)
    err = io.StringIO()
    with contextlib.redirect_stderr(err), contextlib.redirect_stdout(err):
        try:
            pr.check_local_paths(dst)
        except SystemExit:
            return err.getvalue()
    return ""


refused.n = 0
# every offending program is named at once, whatever format, also with a string packed before the path
out = refused({"bin/a": ELF + f"\0{HOME}/.cargo/registry/x.rs\0".encode(),
               "bin/b.exe": PE + f"\0{WIN}\\x.rs\0".encode(),
               "bin/c": MACHO + f"src/lib.rs{USERS}/x.rs".encode()})
out = out.replace(chr(92), "/")  # a Windows host names bin\a
assert all(n in out for n in ("bin/a ", "bin/b.exe ", "bin/c ")), out
print("programs refused")
# mapped names, a directory without a user name, a header's example and a static library pass
bare = "/" + "home/"
out = refused({"bin/a": ELF + f"\0/kairo-src/Compiler/x.k\0{bare}\0{bare}...\0".encode(),
               "include/sqlite3.h": f'"file:{HOME}/data.db"'.encode(),
               "lib/libx.a": b"!<arch>\n" + f"{HOME}/x.c".encode(),
               "notes.md": f"see https://example.org{HOME}".encode()})
assert not out, out
# the public build path in llvm-mingw's libunwind passes, and hides neither a neighbour nor a path after it
assert not refused({"bin/a.exe": PE + f"\0{MINGW}llvm-mingw/llvm-project/libunwind/src/Registers.hpp\0".encode()})
for other in (HOME + "/x.rs", MINGW.replace("llvm-mingw", "kairo") + "x.k", MINGW[:-1] + "-other/x.c"):
    out = refused({"bin/a.exe": PE + f"\0{MINGW}x.cpp\0{other}\0".encode()})
    assert "holds " + "/".join(other.split("/")[:3]) in out, out
print("others accepted")

here, out_dir = root / "src", root / "out"
args = lambda kind: build.output_args(kind, False, "linux", None, here, out_dir)
for kind in ("release", "rc"):
    assert f"{build.ROOT}=/kairo-root" in args(kind) and f"--cxx-flags=-ffile-prefix-map={here}=/kairo-src" in args(kind)
    assert "--source-date-epoch" not in args(kind)
assert args("dev") == build.map_words([(here, ".")])
print("release builds mapped")

# the Rust linker: maps follow whatever flags cargo would have read, the cargo home included
cargo, target = root / "cargo", root / "target"
env = {"CARGO_HOME": str(cargo), "CARGO_TARGET_DIR": str(target), "T_RUSTFLAGS": "-C one"}
maps = [f"--remap-path-prefix={cld.ROOT}=/kairo", f"--remap-path-prefix={cargo}=/cargo",
        f"--remap-path-prefix={target}=/target"]
assert cld.rustflags(env, "T").split("\x1f") == ["-C", "one"] + maps
assert cld.rustflags(env | {"RUSTFLAGS": "-C two"}, "T").split("\x1f") == ["-C", "two"] + maps
assert cld.rustflags(env | {"CARGO_ENCODED_RUSTFLAGS": "-Cthree"}, "T").split("\x1f") == ["-Cthree"] + maps
assert cld.rustflags({}, "T").split("\x1f")[1].endswith(".cargo=/cargo")
print("cargo builds mapped")
