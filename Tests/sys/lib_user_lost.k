// sys::user does not exist where there is no user database: importing it on UEFI
// or the legacy tier fails the build with the tier and the reason.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-elf %S/user_lib/use_user_posix.k 2>&1 || true; } | %FileCheck --check-prefix=LEGACY %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-code16 %S/user_lib/use_user_posix.k 2>&1 || true; } | %FileCheck --check-prefix=LEGACY %s
// LEGACY: user does not exist on legacy: the tier has no user database
