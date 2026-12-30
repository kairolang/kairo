"""A release archive takes no program linked from the ready LLVM archives, nor one that does not say.

    check.py meta <Scripts> <out.cpp>       write build.py's meta source for a program linked from the ready archives
    check.py read <Scripts> <program>       what the program says it was linked from
    check.py package <Scripts> <scratch>    stage_bin on small files that stand for the tools
"""
import sys
from pathlib import Path

mode, scripts, arg = sys.argv[1], sys.argv[2], Path(sys.argv[3])
sys.path[:0] = [scripts, str(Path(scripts).parent)]
import build  # noqa: E402
from llvm import fast  # noqa: E402
from release import package  # noqa: E402

if mode == "meta":
    print(build.write_meta(arg, "tool", 0, "1", "2", "fast").name)
elif mode == "read":
    print("linked from:", fast.linked_from(arg), "- build text:", b"|built=1970-01-01T00:00:00Z" in arg.read_bytes())
else:
    package.STRIP = False
    package.TREE_OVERRIDE = arg / "tree"
    (arg / "tree" / "bin").mkdir(parents=True)

    def attempt(label, odd, tag):
        for t in package.SHIP_BIN:
            word = tag if t == odd else b"kairo-llvm-link:bitcode\0"
            (arg / "tree" / "bin" / t).write_bytes(b"program " + word + (b"" if t in build.TOOLCHAIN else b"x"))
        try:
            package.stage_bin("x86_64-linux-musl", arg / label, set())
            print(f"{label}: packaged", flush=True)
        except SystemExit:
            print(f"{label}: stopped", flush=True)

    attempt("bitcode", None, b"")
    attempt("fast", "kfmt", b"kairo-llvm-link:fast\0")
    attempt("silent", "kals", b"")
    attempt("unknown", "kld", b"kairo-llvm-link:bitcodes\0")
    attempt("not-ours", "llvm-ar", b"")
