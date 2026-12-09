// Runs inputs/libc_checks.c on a target whose os layer stands in for the C
// library and prints its verdict (no RUN line; libc_run.k and
// ../uefi/libc_*.k).

ffi "c" {
    fn libc_checks() -> i32
    fn os_rt_say(msg: *const u8, len: usize)
}

fn report() {
    var s = f"libc checks: {unsafe libc_checks()} failed, done\n"
    unsafe os_rt_say(s.data(), s.size())
}

eval if defined!(__UEFI__) {
    import os::uefi::misc as efi_misc
    import os::uefi::uefibasetype as efi_base
    import os::uefi::uefispec as efi_spec

    ffi "c" fn efi_main(image: efi_base::EFI_HANDLE, st: unsafe *efi_spec::EFI_SYSTEM_TABLE) -> efi_base::EFI_STATUS {
        report()
        unsafe st->RuntimeServices->ResetSystem(efi_misc::EfiResetShutdown, efi_base::EFI_SUCCESS, 0, &null)
        return efi_base::EFI_SUCCESS
    }
} else {
    fn main() -> i32 {
        report()
        return 0
    }
}
