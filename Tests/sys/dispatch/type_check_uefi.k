// sys::simd and sys::text's kernels type-check for UEFI, where x86-64 and
// aarch64 have the same levels as elsewhere.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi, sysroot-aarch64-uefi
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-uefi -A SC392 %S/lib/use_simd.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target aarch64-unknown-uefi -A SC392 %S/lib/use_simd.k 2>&1 | %FileCheck --allow-empty %s
// CHECK-NOT: {{error|warning}}
