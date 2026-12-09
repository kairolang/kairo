// sys::user does not exist on UEFI, which has no user database: importing it
// fails the build with the tier and the reason.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-uefi %S/user_lib/use_user_posix.k 2>&1 || true; } | %FileCheck %s
// CHECK: user does not exist on uefi: the tier has no user database
