// The generator scripts default to the installed toolchain tree, the one a finished build
// replaces, not to a build directory that is gone.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: python3 %S/inputs/generator_default_trees.py %S/../../../Scripts 2>&1 | %FileCheck %s
// CHECK: ship_sysroot_inputs cc: build/x86_64-linux-musl/release/bin/kcc
// CHECK-NEXT: ship_sysroot_inputs kcc_tree: build/x86_64-linux-musl/release
// CHECK-NEXT: ship_sysroot_inputs crt_tree: build/x86_64-linux-musl/release
// CHECK-NEXT: mingw_crt_recipe kcc: build/x86_64-linux-musl/release/bin/kcc
// CHECK-NEXT: wasi_libc_recipe tree: build/x86_64-linux-musl/release
// CHECK-NEXT: build_mingw_crt_direct tree: build/x86_64-linux-musl/release
// CHECK-NEXT: build_wasi_libc_direct tree: build/x86_64-linux-musl/release
