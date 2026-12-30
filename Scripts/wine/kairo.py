#!/usr/bin/env python3
"""Run a Windows-hosted kairo.exe under Wine as if it were a local compiler.

    wine.py kairo [kairo args...]

The exe is $KAIRO_WIN_BIN. Wine, its prefix and its output filtering are
wine.py run's. Every argument that is an absolute POSIX path, or ends in one
after `=` (`--incr-replay=/x/plan.replay`), is passed as a Z: path, as is
$KAIRO_CACHE_DIR: the exe sees the host's root as drive Z:. Relative paths
and the working directory need nothing, since Wine maps the working directory
onto Z: as well.

It is one executable, so a script that runs "the compiler" by path
(fuzz.py replay --kairo) can drive the Windows compiler unchanged.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from wine import run  # noqa: E402


def z_path(p):
    return "Z:" + p if p.startswith("/") else p


def z_arg(a):
    if a.startswith("/"):
        return z_path(a)
    k, eq, v = a.partition("=")
    if eq and k.startswith("-") and v.startswith("/"):
        return k + "=" + z_path(v)
    return a


def main():
    exe = os.environ.get("KAIRO_WIN_BIN", "")
    if not exe or not os.path.isfile(exe):
        sys.stderr.write("wine.py kairo: KAIRO_WIN_BIN does not name a kairo.exe\n")
        return 2
    if os.environ.get("KAIRO_CACHE_DIR"):
        os.environ["KAIRO_CACHE_DIR"] = z_path(os.environ["KAIRO_CACHE_DIR"])
    return run.main([exe] + [z_arg(a) for a in sys.argv[1:]])


if __name__ == "__main__":
    sys.exit(main())
