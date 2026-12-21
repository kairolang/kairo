"""The suite's test format: lit's ShTest, plus a per-test object store.

Every test gets its own object store, %t.store (KAIRO_OBJECT_STORE, exported
ahead of the RUN lines), so a test that turns caches back on never reads an
object another test stored. The store is cleared when the test starts: Output/
outlives the run, and a test must not read objects its own earlier run (or a
retry) stored. The library, runtime and LTO caches stay shared
under the run's KAIRO_CACHE_DIR. A test that names KAIRO_CACHE_DIR itself keeps
its store under that root, which is its own: the export would win over it.
--cache-dir wins over the export, and KAIRO_NO_CACHE=1 still turns the store
off.

--param prune=1 deletes what a test wrote under its %t names as soon as it passes,
so a run of the whole suite needs the disk of its failures only. A failing test
keeps its output, an expected failure too.

A module, not a class in lit.cfg.py: lit pickles the format to its workers.

Self-check: python3 store_format.py --self-check (with lit importable)
"""

import os
import shutil
import sys

import lit.formats
import lit.TestRunner


def _remove(path):
    if os.path.islink(path) or not os.path.isdir(path):
        os.unlink(path)
        return
    shutil.rmtree(path, ignore_errors=True)
    if os.path.lexists(path):
        # a test about permissions leaves directories nobody can list
        os.chmod(path, 0o700)
        for d, dirs, _ in os.walk(path):
            for x in dirs:
                if not os.path.islink(os.path.join(d, x)):
                    os.chmod(os.path.join(d, x), 0o700)
        shutil.rmtree(path, ignore_errors=True)


def prune(tmp_dir, tmp_base):
    """Delete <tmp_base>.*: lit's script and every %t name. The dot ends the test's
    whole file name, so a.k never takes a.k2's output."""
    prefix = os.path.basename(tmp_base) + "."
    try:
        names = os.listdir(tmp_dir)
    except OSError:
        return
    for n in names:
        if n.startswith(prefix):
            try:
                _remove(os.path.join(tmp_dir, n))
            except OSError:
                pass  # output left behind costs disk; it must not fail a test that passed


class PerTestStore(lit.formats.ShTest):
    def execute(self, test, litConfig):
        with open(test.getSourcePath(), encoding="utf-8", errors="replace") as f:
            text = f.read()
        pre = list(self.preamble_commands)
        # a file with no RUN line stays UNRESOLVED: lit runs a preamble alone
        if "RUN:" in text and "KAIRO_CACHE_DIR=" not in text:
            pre.append("rm -rf %t.store")
            pre.append("export KAIRO_OBJECT_STORE=%t.store")
        result = lit.TestRunner.executeShTest(
            test, litConfig, self.execute_external, self.extra_substitutions, pre)
        code = result[0] if isinstance(result, tuple) else result.code
        if litConfig.params.get("prune") and not code.isFailure:
            prune(*lit.TestRunner.getTempPaths(test))
        return result


def _self_check():
    import tempfile

    root = tempfile.mkdtemp(prefix="store-format-")
    try:
        out = os.path.join(root, "Output")
        for rel in ("a.k.script", "a.k.tmp/x/y", "a.k.tmp.exe", "a.k.tmp.locked/in/f", "a.k2.tmp", "aa.k.tmp", "shared/f"):
            p = os.path.join(out, *rel.split("/"))
            os.makedirs(os.path.dirname(p), exist_ok=True)
            with open(p, "w") as f:
                f.write("x")
        outside = os.path.join(root, "outside")
        os.makedirs(outside)
        os.symlink(outside, os.path.join(out, "a.k.tmp.link"), target_is_directory=True)
        os.symlink(outside, os.path.join(out, "a.k.tmp", "link"), target_is_directory=True)
        os.chmod(os.path.join(out, "a.k.tmp.locked", "in"), 0)
        os.chmod(os.path.join(out, "a.k.tmp.locked"), 0)
        prune(out, os.path.join(out, "a.k"))
        assert sorted(os.listdir(out)) == ["a.k2.tmp", "aa.k.tmp", "shared"], os.listdir(out)
        assert os.path.isdir(outside), "a link was followed"
        prune(os.path.join(root, "none"), os.path.join(root, "none", "a.k"))
    finally:
        shutil.rmtree(root, ignore_errors=True)
    print("store_format self-check: ok")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-check"]:
        _self_check()
    else:
        sys.exit(__doc__)
