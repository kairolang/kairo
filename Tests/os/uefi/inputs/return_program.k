// The program of return_shell_x86_64.k (no RUN line): a full image, start
// code and all, whose efi_main returns to the shell.
import os::uefi::uefibasetype::{EFI_HANDLE, EFI_STATUS, EFI_SUCCESS}
import os::uefi::uefispec::EFI_SYSTEM_TABLE

ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
    var v: [i32]
    v.push(1)
    return EFI_SUCCESS
}
