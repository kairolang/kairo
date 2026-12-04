// The builtins stage checks the archive it wrote against the required_symbols
// of every quirk that matched the target (Compiler/Spec/SysRoot.md, Validation): a symbol the archive
// defines passes, one it does not define fails the stage (P010E, exit 3) with
// the symbol and the quirk that asked for it. The share tree here is the real
// one with two quirks added for x86_64 musl: one requires __divti3, which every
// builtins archive defines, the other a name no archive defines.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: ksys, ksys-share, shell, host-linux, host-x86_64, long-tests
// RUN: rm -rf %t && python3 %S/inputs/ksys_env_rt.py %ksys %sysgen_share %t
// RUN: rm %t/share/quirks.toml && cp %sysgen_share/quirks.toml %t/share/quirks.toml
// RUN: printf '\n[quirk.test-required-present]\nmatch_family = ["musl"]\nmatch_arch = ["x86_64"]\nrequired_symbols = ["__divti3"]\n' >> %t/share/quirks.toml
// RUN: printf '\n[quirk.test-required-absent]\nmatch_family = ["musl"]\nmatch_arch = ["x86_64"]\nrequired_symbols = ["__kairo_test_no_such_builtin"]\n' >> %t/share/quirks.toml
// RUN: echo 'env KAIRO_SYSROOT_CACHE=%t/cache %t/tc/bin/ksys --share %t/share "$@"' > %t/ksys.sh
//
// RUN: { sh %t/ksys.sh -j 8 build x86_64-linux-musl --out %t/root 2>&1; echo "exit $?"; } > %t/out
// RUN: %FileCheck %s < %t/out
// CHECK:     ksys: x86_64-linux-musl: stage builtins
// CHECK-NOT: __divti3
// CHECK:     ksys: error [P010E]: {{.*}}the builtins archive libclang_rt.builtins.a does not define __kairo_test_no_such_builtin (quirk test-required-absent)
// CHECK-NOT: __divti3
// CHECK:     exit 3
// RUN: test ! -e %t/root/SYSROOT.toml
//
// Only the logs are worth keeping.
// RUN: rm -rf %t/rt %t/cache
