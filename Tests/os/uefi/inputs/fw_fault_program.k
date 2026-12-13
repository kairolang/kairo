// A UEFI application (no RUN line) for fault_fw_armrv_uefi.k (fw_fault.c):
// a store through boot services faults in the firmware's code; -DBADSP:
// a load through a stack pointer no page maps, in the image's code.

ffi "c" fn fw_fault(st: unsafe *void)
ffi "c" fn bad_sp_fault()

ffi "c" fn efi_main(image: unsafe *void, st: unsafe *void) -> usize {
    eval if defined!(BADSP) {
        unsafe bad_sp_fault()
    } else {
        unsafe fw_fault(st)
    }

    return 0
}
