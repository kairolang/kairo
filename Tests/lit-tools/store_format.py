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

A module, not a class in lit.cfg.py: lit pickles the format to its workers.
"""

import lit.formats
import lit.TestRunner


class PerTestStore(lit.formats.ShTest):
    def execute(self, test, litConfig):
        with open(test.getSourcePath(), encoding="utf-8", errors="replace") as f:
            text = f.read()
        pre = list(self.preamble_commands)
        # a file with no RUN line stays UNRESOLVED: lit runs a preamble alone
        if "RUN:" in text and "KAIRO_CACHE_DIR=" not in text:
            pre.append("rm -rf %t.store")
            pre.append("export KAIRO_OBJECT_STORE=%t.store")
        return lit.TestRunner.executeShTest(
            test, litConfig, self.execute_external, self.extra_substitutions, pre)
