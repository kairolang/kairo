"""Drives the pipeline's cross-LLVM check (build.py _cross_llvm_ready) on a fake tree.

    check.py <repo root> <scratch dir>

The ninja check and Scripts/llvm.py cross are stubbed: each case prints the warning
build.py prints, whether a rebuild would run, and whether the build goes on. Also reads
a VCSRevision.h in LLVM 23's raw-string form.
"""
import importlib.util
import sys
from pathlib import Path
from types import SimpleNamespace

root, scratch = Path(sys.argv[1]), Path(sys.argv[2])
spec = importlib.util.spec_from_file_location("build_under_test", root / "build.py")
build = importlib.util.module_from_spec(spec)
sys.argv = [str(root / "build.py")]
spec.loader.exec_module(build)
build.say = lambda msg: print(msg, flush=True)

T = "x86_64-linux-musl"
PIN = "f71528dff6e1811ced6cdb659f73903f30038756"
cross = scratch / "cross"
build.cross_dir = lambda t: cross / t

vcs = cross / T / "llvm" / "include" / "llvm" / "Support"
vcs.mkdir(parents=True, exist_ok=True)
(vcs / "VCSRevision.h").write_text(f'#define LLVM_REVISION R"({PIN})"\n')
print("raw", build.cross_llvm_built_commit(T))
print("raw fresh:", build.stale_llvm_choice(T, build.cross_llvm_built_commit(T), PIN, None, True,
                                            lambda p: print("NOT ASKED")))

seed = scratch / "seed"
seed.mkdir(parents=True, exist_ok=True)
for exe in ("kairo", "kcc"):
    (seed / (exe + build.EXE)).write_text("")
build.find_kairo = lambda k, host: seed / ("kairo" + build.EXE)


def fake_run(cmd, **kw):
    print("rebuild:", Path(cmd[1]).name, *cmd[2:4], flush=True)
    return SimpleNamespace(returncode=0, stdout="")


build.subprocess = SimpleNamespace(run=fake_run, PIPE=None, STDOUT=None, DEVNULL=None)
lib = cross / T / "llvm" / "lib"


def case(name, why, built, mode, interactive, reply="NOT ASKED"):
    build._cross_llvm_staleness = lambda t: why
    if built:
        lib.mkdir(parents=True, exist_ok=True)
        (lib / "libLLVMCore.a").write_text("")
    elif (lib / "libLLVMCore.a").exists():
        (lib / "libLLVMCore.a").unlink()

    def ask(prompt):
        print("asked:", prompt, flush=True)
        return reply

    ok = build._cross_llvm_ready(SimpleNamespace(stale_llvm=mode), "x86_64-linux-gnu", T, interactive, ask)
    print(f"{name}: ready={ok}", flush=True)


STALE = "is out of date with its sources (ninja has work to do)"
case("current", "", True, None, True)
case("flag use", STALE, True, "use", True)
case("flag rebuild", STALE, True, "rebuild", True)
case("enter", STALE, True, None, True, "")
case("r", STALE, True, None, True, "r")
case("no terminal", STALE, True, None, False)
case("not built", "is not built", False, "use", True)
