// The builtins stage runs the quirks' assert_compiles entries before it
// compiles anything: every entry of every quirk that matched the target is
// compiled for the target at -O0 and at -O2, and one that does not compile
// fails the stage (P010E, exit 3), naming the quirk, the entry and the
// level. Entries that compile pass without a word. A matched quirk with
// post_archive is refused (P009E, exit 2): the builtins stage does not build
// the merge, and a skipped merge would leave the archive without what it
// adds.
//
// The share tree is the real one with test quirks added for x86_64 musl.
// test-bound requires a symbol no archive defines: a ksys that let either
// case through would compile the builtins and stop there, not go on to build
// the whole root.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: ksys, ksys-share, shell, host-linux, host-x86_64
// RUN: rm -rf %t && python3 %S/inputs/ksys_env_rt.py %ksys %sysgen_share %t
// RUN: printf '\n[quirk.test-bound]\nmatch_family = ["musl"]\nmatch_arch = ["x86_64"]\nrequired_symbols = ["__kairo_test_no_such_builtin"]\n' > %t/bound.toml
//
// RUN: rm %t/share/quirks.toml && cp %sysgen_share/quirks.toml %t/share/quirks.toml && cat %t/bound.toml >> %t/share/quirks.toml
// RUN: printf '\n[quirk.test-compiles-ok]\nmatch_family = ["musl"]\nmatch_arch = ["x86_64"]\nassert_compiles = ["int kairo_ok(int x) { return x + 1; }"]\n' >> %t/share/quirks.toml
// RUN: printf '\n[quirk.test-compiles-bad]\nmatch_family = ["musl"]\nmatch_arch = ["x86_64"]\nassert_compiles = ["int kairo_ok2(int x) { return x; }", "int kairo_bad(void) { return kairo_no_such_name; }"]\n' >> %t/share/quirks.toml
// RUN: { env KAIRO_SYSROOT_CACHE=%t/cache1 %t/tc/bin/ksys --share %t/share -j 8 build x86_64-linux-musl --out %t/root1 2>&1; echo "exit $?"; } > %t/assert.out
// RUN: %FileCheck %s --check-prefix=ASSERT < %t/assert.out
// ASSERT:     ksys: x86_64-linux-musl: stage builtins
// ASSERT-NOT: test-compiles-ok
// ASSERT-NOT: __kairo_test_no_such_builtin
// ASSERT:     ksys: error [P010E]: stage builtins failed: quirk test-compiles-bad: assert_compiles entry 2 does not compile at -O0: {{.*}}error
// ASSERT-NEXT: ksys: note [P009N]: compile log: {{.*}}-O0.log
// ASSERT-NOT: __kairo_test_no_such_builtin
// ASSERT:     exit 3
// RUN: test ! -e %t/root1/SYSROOT.toml
//
// RUN: rm %t/share/quirks.toml && cp %sysgen_share/quirks.toml %t/share/quirks.toml && cat %t/bound.toml >> %t/share/quirks.toml
// RUN: printf '\n[quirk.test-post]\nmatch_family = ["musl"]\nmatch_arch = ["x86_64"]\npost_archive = "shims/tf-compare-aliases.c"\n' >> %t/share/quirks.toml
// RUN: { env KAIRO_SYSROOT_CACHE=%t/cache2 %t/tc/bin/ksys --share %t/share -j 8 build x86_64-linux-musl --out %t/root2 2>&1; echo "exit $?"; } > %t/post.out
// RUN: %FileCheck %s --check-prefix=POST < %t/post.out
// POST:      ksys: x86_64-linux-musl: stage builtins
// POST-NEXT: ksys: error [P009E]: quirk test-post: post_archive shims/tf-compare-aliases.c is not supported by the builtins stage
// POST-NOT:  __kairo_test_no_such_builtin
// POST:      exit 2
// RUN: test ! -e %t/root2/SYSROOT.toml
//
// Only the logs are worth keeping.
// RUN: rm -rf %t/rt %t/cache1 %t/cache2
