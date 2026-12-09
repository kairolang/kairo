// EDK2 types UINTN `unsigned long long` on every architecture; on riscv64
// Kairo's u64 is `unsigned long`. A `*u64` handed to a `UINTN *` parameter
// of a boot-services function pointer goes to C as the header spells it, so
// the image builds.

import os::uefi::uefibasetype::{
    EFI_HANDLE,
    EFI_STATUS,
    EFI_SUCCESS,
}
import os::uefi::uefispec::EFI_SYSTEM_TABLE

ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
    var at: u64 = 0
    unsafe st->BootServices->WaitForEvent(
        1,
        unsafe &st->ConIn->WaitForKey,
        unsafe &at,
    )

    return EFI_SUCCESS
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-riscv64-uefi
// RUN: rm -f %t.efi
// RUN: %kairo %s --target=riscv64-unknown-uefi -o %t.efi
// RUN: test -s %t.efi
