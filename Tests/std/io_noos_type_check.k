// std::io on the tiers with no C library: UEFI and legacy BIOS keep it (it writes through
// sys's console), and a program that names only the std root's c_char builds too, since the root
// loads io. Both used to fail in the C headers io.k imported (fflush and write undeclared).
// (inputs/io_tiers_print.k, inputs/io_tiers_root_only.k)

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, sysroot-aarch64-uefi
// RUN: %kairo --type-check-only --target x86_64-unknown-uefi -A SC392 %S/inputs/io_tiers_print.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --target aarch64-unknown-uefi -A SC392 %S/inputs/io_tiers_print.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --target i686-unknown-none-elf -A SC392 %S/inputs/io_tiers_print.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --target i686-unknown-none-code16 -A SC392 %S/inputs/io_tiers_print.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --target x86_64-unknown-uefi -A SC392 %S/inputs/io_tiers_root_only.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --target i686-unknown-none-elf -A SC392 %S/inputs/io_tiers_root_only.k 2>&1 | %FileCheck --allow-empty %s
// CHECK-NOT: {{error|warning}}
