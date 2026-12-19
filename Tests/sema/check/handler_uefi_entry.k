// A UEFI program is checked from the entry it has: efi_main is read as main
// is, so a crash it can reach with no @handler(crash) in the program gets the
// default's warning (SC392W) whichever of the two it starts at, and a
// program that defines the handler gets none. (inputs/own_entry_crash.k)

fn check(n: i32) -> i32 {
    assert n > 0
    return n
}

ffi "c" fn efi_main(image: unsafe *void, st: unsafe *void) -> usize {
    return check(1) as usize
}

// WARN: warning [SC392W]: the program defines no '@handler(crash)': when it crashes, the target's default handler runs
// WARN: note [SC392N]: the program can crash from here: it has an 'assert'
// NONE-NOT: SC392

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, sysroot-aarch64-uefi
// RUN: %kairo %s --type-check-only --target=x86_64-unknown-uefi 2>&1 | %FileCheck %s --check-prefix=WARN
// RUN: %kairo %s --type-check-only --target=x86_64-unknown-uefi --freestanding 2>&1 | %FileCheck %s --check-prefix=WARN
// RUN: %kairo %s --type-check-only --target=aarch64-unknown-uefi 2>&1 | %FileCheck %s --check-prefix=WARN
// RUN: %kairo %s %S/inputs/own_entry_crash.k --type-check-only --target=x86_64-unknown-uefi 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
