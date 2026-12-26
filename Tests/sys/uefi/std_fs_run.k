// Tests/std/fs_portable_run.k under UEFI, on the boot volume.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.efi
// RUN: %kairo %S/../../std/fs_portable_run.k --target=x86_64-unknown-uefi -A SC392 -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "fs portable done" | %FileCheck %S/../../std/fs_portable_run.k %}
