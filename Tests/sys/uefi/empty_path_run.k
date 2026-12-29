// An empty path is NotFound for every sys::fs call under UEFI: the program of
// Tests/sys/lib_fs_empty_path_run.k.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../lib_fs_empty_path_run.k --target=x86_64-unknown-uefi -A SC392 -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "wrong" | %FileCheck %S/../lib_fs_empty_path_run.k %}
