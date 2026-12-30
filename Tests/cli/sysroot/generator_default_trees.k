// The generator scripts default to the installed toolchain tree, the one a finished build
// replaces, not to a build directory that is gone.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: python3 %S/inputs/generator_default_trees.py %S/../../../Scripts 2>&1 | %FileCheck %s
// CHECK: sysroot.inputs cc: build/x86_64-linux-musl/release/bin/kcc
// CHECK-NEXT: sysroot.inputs kcc_tree: build/x86_64-linux-musl/release
// CHECK-NEXT: sysroot.inputs crt_tree: build/x86_64-linux-musl/release
// CHECK-NEXT: sysroot.mingw_recipe kcc: build/x86_64-linux-musl/release/bin/kcc
// CHECK-NEXT: sysroot.wasi_recipe tree: build/x86_64-linux-musl/release
// CHECK-NEXT: sysroot.mingw_build tree: build/x86_64-linux-musl/release
// CHECK-NEXT: sysroot.wasi_build tree: build/x86_64-linux-musl/release
