// A `=> expr` line of a function that returns nothing runs its expression:
// sys::fs::sync_data syncs on UEFI and BIOS. A bare return there loses data.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: sed -n '/^pub fn sync_data(/,/^}/p' %t.sys/fs.k | %FileCheck %s

// CHECK: defined!(__UEFI__) {
// CHECK: sync_all_uefi(h)
// CHECK: defined!(__kairo_env_code16__)
// CHECK: sync_all_legacy(h)
