"""check.py <build.py> <scratch dir>: the build id of two builds of one tree, each
done by another compiler in another directory."""
import importlib.util
import sys
from pathlib import Path

spec = importlib.util.spec_from_file_location("kairo_build", sys.argv[1])
build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build)
top = Path(sys.argv[2]).resolve()

(top / "src").mkdir(parents=True)
(top / "src" / "a.k").write_text("fn f() {}\n")


def stage(toolchain, out, repro, lib_dir=None):
    kairo = top / toolchain / "bin" / "kairo"
    kairo.parent.mkdir(parents=True, exist_ok=True)
    kairo.write_text(f"built in {toolchain}\n")
    words = ["-O3"]
    if repro:
        words += build.reproducible_args("linux", 1, top, top / out, top / toolchain, lib_dir)
    places = [top / out, top / toolchain, top]
    return words, build.build_id([("src", top / "src")], kairo, top / "no-llvm", words, places, repro)


def same(a, b):
    return "same" if a == b else "differs"


b_words, b = stage("a/much/longer/path", "B", True)
_, c = stage("B", "C", True)
print("reproducible:", same(b, c))
print("plain:", same(stage("a/much/longer/path", "B", False)[1], stage("B", "C", False)[1]))
(top / "src" / "a.k").write_text("fn g() {}\n")
print("edited source:", same(c, stage("B", "C", True)[1]))

# The compiler's own tree lies inside the checkout: its map must come after the checkout's.
words, _ = stage("B", "C", True, top / "lib")
print(" ".join(w.split("=")[-1] for w in words if w.startswith("--cxx-flags=-ffile-prefix-map=")))
