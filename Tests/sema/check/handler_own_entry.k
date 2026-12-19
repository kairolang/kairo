// An image that enters at an --entry of its own gets none of the os layer's
// start code: no system table and no fault vectors. On UEFI aarch64 and
// loongarch64 the crash default then has no console, so the program must
// define a @handler(crash) (SC392E, as for a target with no runtime); x86's
// serial port and riscv64's SBI console need no table. A @handler(signal)
// of such an image never runs (SC001W). The default entry is not affected.
// (inputs/own_entry_crash.k, inputs/own_entry_signal.k)

ffi "c" fn my_entry(image: unsafe *void, st: unsafe *void) -> usize {
    return 0
}

fn main() -> i32 {
    return 0
}

// SILENT: error [SC392E]: a program on this target must define a function marked '@handler(crash)'
// NONE-NOT: SC392
// NONE-NOT: SC001W
// NEVER: warning [SC001W]: this '@handler(signal)' never runs: the image enters at its own --entry
// RUNS-NOT: SC001W

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-aarch64-uefi, sysroot-loongarch64-uefi
// RUN: { %kairo %s --type-check-only --target=aarch64-unknown-uefi --entry my_entry || true; } 2>&1 | %FileCheck %s --check-prefix=SILENT
// RUN: { %kairo %s --type-check-only --target=loongarch64-unknown-uefi --freestanding --entry my_entry || true; } 2>&1 | %FileCheck %s --check-prefix=SILENT
// RUN: %kairo %s %S/inputs/own_entry_crash.k --type-check-only --target=aarch64-unknown-uefi --entry my_entry 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// RUN: %kairo %s --type-check-only --target=x86_64-unknown-uefi --entry my_entry 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// RUN: %kairo %s --type-check-only --target=riscv64-unknown-uefi --entry my_entry 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// RUN: %kairo %s %S/inputs/own_entry_crash.k %S/inputs/own_entry_signal.k --type-check-only --target=aarch64-unknown-uefi --entry my_entry 2>&1 | %FileCheck %s --check-prefix=NEVER
// RUN: %kairo %s %S/inputs/own_entry_crash.k %S/inputs/own_entry_signal.k --type-check-only --target=x86_64-unknown-uefi --entry my_entry 2>&1 | %FileCheck %s --check-prefix=NEVER
// RUN: %kairo %s %S/inputs/own_entry_crash.k %S/inputs/own_entry_signal.k --type-check-only --target=aarch64-unknown-uefi 2>&1 | %FileCheck %s --check-prefix=RUNS --allow-empty
// RUN: %kairo %s %S/inputs/own_entry_crash.k %S/inputs/own_entry_signal.k --type-check-only --target=x86_64-unknown-uefi --freestanding 2>&1 | %FileCheck %s --check-prefix=RUNS --allow-empty
