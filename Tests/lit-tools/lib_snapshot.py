"""One copy of Lib/{builtin,std,rt} per lit run, for the suite's compiler roots.

The compiler reads every header of the library through the files it names, and
a precompiled header records their size and mtime. A commit that edits
Lib/rt/global_alloc.h while the run is in progress would fail every compile
that loads one built before the edit, so the run reads a snapshot and the live
tree is free to change.

The snapshot is <base>/<id>/Lib/{builtin,std,rt}. Lib is the directory the
compiler takes the runtime from (the parent of the builtin tree), and paths in
diagnostics keep their "Lib/std/io.k" tail. rt/mimalloc is a vendored
submodule that does not change with a commit: the snapshot links it to the live
one instead of copying megabytes per run, and the link is not followed.
llvm-runtimes is linked the same way: the compiler looks beside the builtin tree
for the compiler-rt sources a bare-metal link compiles.

A test that hands a live library tree to the compiler itself (`%S/../../Lib/std`
as an input or a root, or a source line that imports a library header by its
path, `"../../Lib/std/env.h"`) would meet two roots of one name, so SnapshotStore
gives that test the live tree for its %kairo, %kcc and the other substitutions
that carry the snapshot's path. One that gives the whole Lib directory as a -I root
finds Lib/sys there as the sys root, one name and one directory, so its --sys-dir names
the live Lib/sys instead of the generated tree.

Self-check: python3 lib_snapshot.py --self-check
"""

import os
import re
import shutil
import sys
import tempfile
import time

from store_format import PerTestStore

ENV = "KAIRO_LIT_LIB"
PARTS = ("builtin", "std", "rt")
VENDORED = "mimalloc"  # under rt/
RUNTIMES = "llvm-runtimes"
STALE_SECS = 86400


def _copy(live_lib, dest_lib):
    for part in PARTS:
        src = os.path.join(live_lib, part)
        if not os.path.isdir(src):
            continue
        # symlinks=True keeps a link a link; only rt/mimalloc is left out
        skip = (lambda d, names: [n for n in names if n == VENDORED]) if part == "rt" else None
        shutil.copytree(src, os.path.join(dest_lib, part), symlinks=True, ignore=skip)
    vendored = os.path.join(live_lib, "rt", VENDORED)
    if os.path.isdir(vendored) and os.path.isdir(os.path.join(dest_lib, "rt")):
        os.symlink(os.path.realpath(vendored), os.path.join(dest_lib, "rt", VENDORED),
                   target_is_directory=True)
    runtimes = os.path.join(live_lib, RUNTIMES)
    if os.path.isdir(runtimes):
        os.symlink(os.path.realpath(runtimes), os.path.join(dest_lib, RUNTIMES),
                   target_is_directory=True)


def _sweep(base):
    """Remove snapshots of runs that ended long ago (own directories only)."""
    now = time.time()
    for name in os.listdir(base):
        p = os.path.join(base, name)
        try:
            if os.path.isdir(p) and not os.path.islink(p) and now - os.path.getmtime(p) > STALE_SECS:
                shutil.rmtree(p, ignore_errors=True)
        except OSError:
            pass


def snapshot(live_lib, base):
    """The Lib directory this run reads: a snapshot of live_lib, made once.

    The first caller (lit's main process, where lit.cfg.py is evaluated) copies
    and exports the result in KAIRO_LIT_LIB; a process that evaluates the config
    again gets the same directory. Anything that stops the copy (no symlinks on
    the host, a full disk) leaves the run on the live tree.
    """
    have = os.environ.get(ENV)
    if have and os.path.isdir(os.path.join(have, "builtin")):
        return have
    if not os.path.isfile(os.path.join(live_lib, "builtin", "module.k")):
        return live_lib
    try:
        os.makedirs(base, exist_ok=True)
        _sweep(base)
        # built under a temporary name and renamed: the run's directory is whole or absent
        tmp = tempfile.mkdtemp(prefix="tmp-", dir=base)
        try:
            os.makedirs(os.path.join(tmp, "Lib"))
            _copy(live_lib, os.path.join(tmp, "Lib"))
            run = os.path.join(base, "%d-%d" % (time.time(), os.getpid()))
            os.rename(tmp, run)
        except BaseException:
            shutil.rmtree(tmp, ignore_errors=True)
            raise
    except OSError as e:
        sys.stderr.write("lit: no library snapshot (%s); reading %s\n" % (e, live_lib))
        return live_lib
    os.environ[ENV] = os.path.join(run, "Lib")
    return os.environ[ENV]


# A RUN line that names Lib/builtin, Lib/std or Lib/rt, or the bare Lib directory (a link to it,
# a copy of it). A line with %clangxx only puts Lib on a C++ include path: no second root.
_NAMES_LIVE = re.compile(r"Lib/(builtin|std|rt)\b|\.\./Lib(?=[\s\"']|$)")


# A source line that imports or includes a library file by a quoted path: the header is the
# live one, and the module that owns it would come from the snapshot.
_QUOTES_LIVE = re.compile(r'"[^"]*Lib/(builtin|std|rt)/[^"]*"')


def names_live_library(text):
    for l in text.split("\n"):
        if "RUN:" in l:
            if "%clangxx" not in l and _NAMES_LIVE.search(l):
                return True
        elif not l.lstrip().startswith("//") and _QUOTES_LIVE.search(l):
            return True
    return False


# A RUN line that gives the compiler the bare Lib directory as a -I root: it finds Lib/sys there,
# the library lit names with --sys-dir, so the two must be the same directory.
_LIB_ROOT = re.compile(r"-I\s*\S*\.\./Lib(?=[\s\"']|$)")


def names_lib_root(text):
    return any("RUN:" in l and "%clangxx" not in l and _LIB_ROOT.search(l) for l in text.split("\n"))


def live_substitutions(substitutions, snap, live, swap=()):
    """The substitutions whose value carries the snapshot's path, with the live path instead, and
    each (old, new) word of `swap` replaced.

    The key is a regex in lit and these come before the config's own, so it must not
    swallow a longer name: %kairo stops short of %kairo_bin.
    """
    out = []
    for k, v in substitutions:
        if not isinstance(v, str):
            continue
        new = v.replace(snap, live) if snap else v
        for old, repl in swap:
            new = new.replace(old, repl)
        if new != v:
            out.append((re.escape(k) + r"(?!\w)", new))
    return out


class SnapshotStore(PerTestStore):
    """PerTestStore that reads the live library for a test that names it (see the top)."""

    snap = live = None
    sys_dir = None  # the --sys-dir word lit gives the compiler, as it is spelled in a command
    live_sys_dir = None  # the same word for the live Lib/sys, for a test that names the whole Lib

    def use_snapshot(self, snap, live):
        if snap != live:
            self.snap, self.live = snap, live

    def execute(self, test, litConfig):
        if not self.snap and not self.sys_dir:
            return super().execute(test, litConfig)
        with open(test.getSourcePath(), encoding="utf-8", errors="replace") as f:
            text = f.read()
        snap = self.snap if self.snap and names_live_library(text) else None
        swap = ()
        if self.sys_dir and names_lib_root(text):
            # the live Lib/sys is the generator's input: a test that imports sys::* here sees it, not generated output
            swap = ((self.sys_dir, self.live_sys_dir),)
        if not snap and not swap:
            return super().execute(test, litConfig)
        keep = self.extra_substitutions
        self.extra_substitutions = list(keep) + live_substitutions(
            test.config.substitutions, snap, self.live, swap)
        try:
            return super().execute(test, litConfig)
        finally:
            self.extra_substitutions = keep


def _self_check():
    root = tempfile.mkdtemp(prefix="libsnap-")
    try:
        live = os.path.join(root, "live", "Lib")
        outside = os.path.join(root, "vendor")
        for rel, body in (("builtin/module.k", "m"), ("builtin/base/a.k", "a"), ("std/io.k", "io"),
                          ("rt/global_alloc.h", "old"), ("os/skip.k", "os")):
            p = os.path.join(live, *rel.split("/"))
            os.makedirs(os.path.dirname(p), exist_ok=True)
            with open(p, "w") as f:
                f.write(body)
        os.makedirs(os.path.join(outside, "src"))
        with open(os.path.join(outside, "src", "static.c"), "w") as f:
            f.write("c")
        os.symlink(outside, os.path.join(live, "rt", VENDORED), target_is_directory=True)
        os.symlink(outside, os.path.join(live, RUNTIMES), target_is_directory=True)
        base = os.path.join(root, "out", "lit-lib")

        os.environ.pop(ENV, None)
        got = snapshot(live, base)
        assert got == os.path.join(os.path.dirname(got), "Lib") and got.startswith(base + os.sep), got
        for rel in ("builtin/module.k", "builtin/base/a.k", "std/io.k", "rt/global_alloc.h"):
            assert os.path.isfile(os.path.join(got, *rel.split("/"))), rel
        assert not os.path.exists(os.path.join(got, "os")), "only builtin, std, rt are copied"
        mi = os.path.join(got, "rt", VENDORED)
        assert os.path.islink(mi) and os.path.realpath(mi) == os.path.realpath(outside), "mimalloc is linked"
        assert os.path.isfile(os.path.join(mi, "src", "static.c"))
        assert os.path.realpath(os.path.join(got, RUNTIMES)) == os.path.realpath(outside), "llvm-runtimes is linked"

        # an edit of the live tree after the snapshot does not reach it
        with open(os.path.join(live, "rt", "global_alloc.h"), "w") as f:
            f.write("new")
        with open(os.path.join(got, "rt", "global_alloc.h")) as f:
            assert f.read() == "old"

        # the same run (a second evaluation of the config) gets the same directory, no second copy
        assert snapshot(live, base) == got
        assert len(os.listdir(base)) == 1, os.listdir(base)

        # a different run gets its own; neither leaves a temporary directory behind
        os.environ.pop(ENV)
        time.sleep(1.1)
        other = snapshot(live, base)
        assert other != got and len(os.listdir(base)) == 2, os.listdir(base)
        assert not [n for n in os.listdir(base) if n.startswith("tmp-")]

        # a snapshot older than a day is swept at the next run, and the link target survives it
        old = os.path.dirname(got)
        t = time.time() - 2 * STALE_SECS
        os.utime(old, (t, t))
        os.environ.pop(ENV)
        time.sleep(1.1)
        third = snapshot(live, base)
        assert not os.path.exists(old) and os.path.isdir(os.path.dirname(third)), os.listdir(base)
        assert os.path.isfile(os.path.join(outside, "src", "static.c")), "rmtree followed the link"

        # no builtin tree: the live path comes back and nothing is made
        os.environ.pop(ENV)
        assert snapshot(os.path.join(root, "nope"), os.path.join(root, "x")) == os.path.join(root, "nope")
        assert not os.path.exists(os.path.join(root, "x"))

        # which tests read the live tree, and what they get
        assert names_live_library("// RUN: %kairo %S/../../Lib/builtin/module.k --type-check-only")
        assert names_live_library("// RUN: ln -s %S/../../../Lib %t.d/lib")
        assert names_live_library('ffi "c" import "../../Lib/std/env.h"')
        assert not names_live_library("// Lib/std/env.h declares only what std::env calls")
        assert not names_live_library('    io::println("see Lib")')
        assert names_live_library("// RUN: cp -r %S/../../../Lib/rt %t.d/L")
        assert not names_live_library("// RUN: %clangxx -std=c++23 -I %S/../../Lib %t.d/use.cc")
        assert not names_live_library("// Lib/builtin/string.k declares op ==\n// RUN: %kairo %s")
        assert not names_live_library("// RUN: %kairo %s --ffi-include %S/../../Lib/os/include")
        subs = [("%kairo_bin", "/k/kairo"), ("%kairo", "/k/kairo --std-dir=/s/Lib/std"),
                ("%kairo_overlay", "/k/kairo --std-dir=/s/Lib/std"), ("%FileCheck", "/f/FileCheck")]
        live_subs = live_substitutions(subs, "/s/Lib", "/l/Lib")
        assert [k for k, v in live_subs] == [r"%kairo(?!\w)", r"%kairo_overlay(?!\w)"]
        assert all("/l/Lib/std" in v for k, v in live_subs)
        line = "%kairo_bin %kairo %kairo_overlay"
        for k, v in live_subs:
            line = re.sub(k, v, line)
        assert line == "%kairo_bin /k/kairo --std-dir=/l/Lib/std /k/kairo --std-dir=/l/Lib/std", line

        # the whole Lib directory as a -I root: --sys-dir names its Lib/sys
        assert names_lib_root("// RUN: %kcc -O0 -I %S/../../../Lib -c %S/../../../Lib/os/include/a.c")
        assert not names_lib_root("// RUN: %kcc -I %S/../../../Lib/rt/mimalloc/include -c a.c")
        assert not names_lib_root("// RUN: %clangxx -I %S/../../Lib %t.d/use.cc")
        word = "--sys-dir=/s/sys"
        subs = [("%kairo", "/k/kairo " + word + " -v"), ("%kcc", "/k/kcc -Xkairo " + word + " -Xkairo -v"),
                ("%FileCheck", "/f/FileCheck")]
        swapped = live_substitutions(subs, None, None, ((word, "--sys-dir=/l/Lib/sys"),))
        assert swapped == [(r"%kairo(?!\w)", "/k/kairo --sys-dir=/l/Lib/sys -v"),
                           (r"%kcc(?!\w)", "/k/kcc -Xkairo --sys-dir=/l/Lib/sys -Xkairo -v")], swapped
    finally:
        os.environ.pop(ENV, None)
        shutil.rmtree(root, ignore_errors=True)
    print("lib_snapshot self-check: ok")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-check"]:
        _self_check()
    else:
        sys.exit(__doc__)
