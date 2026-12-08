// A crash in a UEFI application writes its message to the firmware console
// and leaves through the boot services' Exit, so firmware gets control back:
// here an index past the end of a vector.

import os::uefi::uefibasetype::{EFI_HANDLE, EFI_STATUS, EFI_SUCCESS}
import os::uefi::uefispec::EFI_SYSTEM_TABLE

ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
    var v: [i32]
    v.push(1)
    var at = v.size() + 249
    if v[at] == 0 {
        return 1
    }
    return EFI_SUCCESS
}

// CHECK: index 250 is out of bounds for length 1

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi
// RUN: rm -f %t.efi
// RUN: %kairo %s --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "out of bounds for length 1" | %FileCheck %s %}
