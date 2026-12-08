// On a target with no OS, sys::info::temp_dir does not exist: each use is a
// compile error naming the reason, never a failure at run time.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-uefi %S/gaps_lib/use_temp_noos.k 2>&1 || true; } | %FileCheck %s
// CHECK: use_temp_noos.k:7:16: error [SC396E]: 'temp_dir' is unavailable: a target with no OS has no file system to keep temporary files in
