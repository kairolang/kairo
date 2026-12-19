#!/usr/bin/env python3
"""generator_default_trees.py: the generator scripts default to the installed toolchain tree, the
one a finished build replaces, not to a build directory that is gone."""
import argparse
import sys
from pathlib import Path

scripts = Path(sys.argv[1]).resolve()
sys.path.insert(0, str(scripts))
import build_mingw_crt_direct  # noqa: E402
import build_wasi_libc_direct  # noqa: E402
import mingw_crt_recipe  # noqa: E402
import ship_sysroot_inputs  # noqa: E402
import wasi_libc_recipe  # noqa: E402

defaults: dict = {}


def stop_at_parse(self, *args, **kw):
    defaults.update({x.dest: x.default for x in self._actions})
    raise SystemExit(0)


argparse.ArgumentParser.parse_args = stop_at_parse
for mod in (ship_sysroot_inputs, mingw_crt_recipe, wasi_libc_recipe, build_mingw_crt_direct, build_wasi_libc_direct):
    defaults.clear()
    try:
        mod.main()
    except SystemExit:
        pass
    for dest in ("cc", "kcc", "kcc_tree", "crt_tree", "tree"):
        if dest in defaults:
            print(f"{mod.__name__} {dest}:", Path(defaults[dest]).relative_to(scripts.parent))
