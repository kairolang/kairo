// A root's SYSROOT.toml records the LLVM its prebuilt runtimes (libc++,
// libunwind, compiler-rt builtins) were built by. A major other than the
// toolchain's is refused wherever the manifest is read, the link and
// `ksys validate` alike: such runtimes link without a word and compute wrong
// results (f128 libcalls on windows-gnu). A manifest with no llvm_version is a
// root of the user's own and is not checked. The target has no bundled root,
// so the --sysroot given here is the one resolved.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: ksys, shell
// RUN: rm -rf %t && mkdir -p %t/old/include %t/old/lib %t/own/include %t/own/lib %t/empty
// RUN: printf 'triple = "x86_64-unknown-linux-android"\nllvm_version = "1.0.0"\ninclude_dirs = ["include"]\nlib_dirs = ["lib"]\n' > %t/old/SYSROOT.toml
// RUN: printf 'triple = "x86_64-unknown-linux-android"\ninclude_dirs = ["include"]\nlib_dirs = ["lib"]\n' > %t/own/SYSROOT.toml
//
// RUN: { %kairo %s --print-dirs --sysroot=%t/old --target=x86_64-unknown-linux-android 2>&1 || true; } | %FileCheck %s --check-prefix=OLD
// OLD: llvm_version 1.0.0 does not match this toolchain's LLVM {{[1-9][0-9]*\.[0-9]+\.[0-9]+}}: the sysroot's runtimes were built by another LLVM; rebuild it with `ksys build x86_64-unknown-linux-android --out <dir>`
//
// RUN: { %kairo %s --print-dirs --sysroot=%t/own --target=x86_64-unknown-linux-android 2>&1 || true; } | %FileCheck %s --check-prefix=OWN
// OWN-NOT: does not match
// OWN: sysroot: {{.*}}own (manifest)
//
// RUN: { %ksys --share %t/empty validate %t/old 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=VALIDATE
// VALIDATE: ksys: error [P010E]: validation failed at manifest: {{.*}}SYSROOT.toml: llvm_version 1.0.0 does not match this toolchain's LLVM
// VALIDATE: exit 3
