"""Drives build.py's link_sysroot on fake trees.

    check.py <repo root> <scratch dir>

A fake main checkout (with a git worktree beside it) and a fake seed tree hold only
sysroot directories; nothing is built. Prints which sysroot each case links.
"""
import importlib.util
import sys
from pathlib import Path

root, scratch = Path(sys.argv[1]), Path(sys.argv[2])
spec = importlib.util.spec_from_file_location("build_under_test", root / "build.py")
build = importlib.util.module_from_spec(spec)
sys.argv = [str(root / "build.py")]
spec.loader.exec_module(build)

T = "x86_64-linux-musl"


class Prog:
    def log(self, msg):
        pass


def sysroot(base, *targets):
    for t in targets:
        (base / t).mkdir(parents=True, exist_ok=True)
    return base


main = scratch / "main"
sysroot(main / "build" / T / "release" / "sysroot", T, "aarch64-linux-musl")
seed = scratch / "seed"
(seed / "bin").mkdir(parents=True)
(seed / "bin" / "kairo").write_text("")
sysroot(seed / "sysroot", T)
wt = main / "build" / "wt" / "w1"
(wt / "build").mkdir(parents=True)
(main / ".git" / "worktrees" / "w1").mkdir(parents=True)
(wt / ".git").write_text(f"gitdir: {main / '.git' / 'worktrees' / 'w1'}\n")


def run(name, tree, out):
    build.ROOT = tree
    out.mkdir(parents=True, exist_ok=True)
    build.link_sysroot(out, T, Prog(), seed / "bin" / "kairo")
    dst = out / "sysroot"
    if not dst.exists():
        print(f"{name}: none")
        return
    real = dst.resolve()
    which = "main" if main / "build" / T / "release" in real.parents else "seed" if seed in real.parents else "tree"
    print(f"{name}: {which}, {len(list(dst.iterdir()))} targets, {'link' if dst.is_symlink() else 'dir'}")


print("main root:", build.main_checkout(wt) == main, build.main_checkout(main), build.main_checkout(scratch / "nowhere"))
run("worktree out", wt, wt / "build" / "rel")
run("worktree again", wt, wt / "build" / "rel")
run("main out", main, main / "build" / "rel")
own = scratch / "own"
sysroot(own / "build" / T / "release" / "sysroot", T)
run("own release", own, own / "build" / "rel")
print("relative:", not Path((own / "build" / "rel" / "sysroot").readlink()).is_absolute())
bare = scratch / "bare"
run("no release anywhere", bare, bare / "build" / "rel")
(wt / "build" / "stage").mkdir()
(wt / "build" / "stage" / "sysroot").mkdir()
run("existing", wt, wt / "build" / "stage")
nomain = scratch / "nomain" / "build" / "wt" / "w2"
nomain.mkdir(parents=True)
(nomain / ".git").write_text(f"gitdir: {scratch / 'nomain' / '.git' / 'worktrees' / 'w2'}\n")
run("worktree, main has no release", nomain, nomain / "build" / "rel")
