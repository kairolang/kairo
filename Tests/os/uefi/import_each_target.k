// os::uefi type-checks on every UEFI target: a status code whose type is as
// wide as the target's UINTN, a GUID as a value, an enumerator, a protocol's
// struct with a member function, and an EFI 1.x name from os::legacy.

import os::legacy::efi_misc::{EFI_1_10_SYSTEM_TABLE_REVISION, SIMPLE_TEXT_OUTPUT_INTERFACE}
import os::uefi::image as uefi_image
import os::uefi::misc::{EFI_LOADED_IMAGE_PROTOCOL_GUID, EfiResetShutdown}
import os::uefi::uefibasetype::{EFI_GUID, EFI_HANDLE, EFI_INVALID_PARAMETER, EFI_STATUS, EFI_SUCCESS}
import os::uefi::uefispec::{EFI_BOOT_SERVICES, EFI_SYSTEM_TABLE, EFI_SYSTEM_TABLE_SIGNATURE}

fn clear(out: unsafe *SIMPLE_TEXT_OUTPUT_INTERFACE) -> EFI_STATUS {
    return unsafe out->ClearScreen(out)
}

ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
    var guid: EFI_GUID = EFI_LOADED_IMAGE_PROTOCOL_GUID
    var bs: unsafe *EFI_BOOT_SERVICES = unsafe st->BootServices
    if unsafe st->Hdr.Signature != EFI_SYSTEM_TABLE_SIGNATURE || guid.Data1 == 0 || bs == &null {
        return EFI_INVALID_PARAMETER
    }
    if unsafe st->Hdr.Revision < (EFI_1_10_SYSTEM_TABLE_REVISION as u32) || uefi_image::image_handle() != image {
        return EFI_INVALID_PARAMETER
    }
    unsafe {
        st->RuntimeServices->ResetSystem(EfiResetShutdown, EFI_SUCCESS, 0, &null)
    }
    return unsafe clear(st->ConOut)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, sysroot-i686-uefi, sysroot-aarch64-uefi, sysroot-armv7-uefi, sysroot-riscv64-uefi, sysroot-loongarch64-uefi
// RUN: %kairo %s --target=x86_64-unknown-uefi --type-check-only
// RUN: %kairo %s --target=i686-unknown-uefi --type-check-only
// RUN: %kairo %s --target=aarch64-unknown-uefi --type-check-only
// RUN: %kairo %s --target=armv7-unknown-uefi --type-check-only
// RUN: %kairo %s --target=riscv64-unknown-uefi --type-check-only
// RUN: %kairo %s --target=loongarch64-unknown-uefi --type-check-only
