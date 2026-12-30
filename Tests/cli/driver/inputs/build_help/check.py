"""build.py's two help screens, and its words for a missing seed, submodule and Python version.

    check.py <repo root> <scratch folder>
"""
import contextlib
import importlib.util
import io
import os
import re
import sys
from pathlib import Path

root, scratch = Path(sys.argv[1]).resolve(), Path(sys.argv[2])


def load():
    spec = importlib.util.spec_from_file_location("build_under_test", root / "build.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def words(f, *args):
    out = io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
        try:
            f(*args)
        except SystemExit as e:
            if isinstance(e.code, str):
                print(e.code)
    return out.getvalue()


def help_text(flag):
    sys.argv = ["build.py", flag]
    return words(build.parse_args)


build = load()
short, full = help_text("--help"), help_text("--help-dev")
print("help fits one screen:", short.count("\n") <= 45)
print("help names --print-jobs:", "--print-jobs" in short)
# every option the parser takes has an entry in the full help, and every one of the short help's too
# (up to Python 3.12 an entry repeats the value: -j N, --jobs N)
options = lambda text: set(re.findall(r"^  (?:-\w(?: \S+)?, )?(--[\w-]+)", text, re.M))
print("full help keeps the short help's options:", options(short) < options(full))
source = (root / "build.py").read_text()
known = set(re.findall(r'(?:add|add_argument)\((?:"-\w", )?"(--[\w-]+)"', source))
print("options without an entry in the full help:", sorted(known - options(full)))

os.environ.pop("KAIRO_SEED", None)
os.environ["PATH"] = str(scratch)
build.ROOT = scratch
print(words(build.find_kairo, None, "x86_64-linux-gnu"), end="")
print(words(build.check_submodules), end="")
sys.version_info = (3, 10, 0)
print(words(load), end="")
