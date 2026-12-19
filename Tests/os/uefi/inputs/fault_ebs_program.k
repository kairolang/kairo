// After ExitBootServices (no RUN line): a load from an address no page maps
// faults, and the fault reaches the program's @handler(signal) through the
// runtime's own vectors, which replace the firmware's with boot services.
// -DBOOT: the same with boot services up, through the vectors the start
// code installs in front of the firmware's.

import os::uefi::image as uefi_image

ffi "c" fn os_rt_say(msg: unsafe *const u8, len: usize)

static tag: [u8; 6] = ['m' as u8, 'i' as u8, 'n' as u8, 'e' as u8, ':' as u8, ' ' as u8]

@handler(signal)
@no_warn(SC391W)
fn on_signal(msg: *const u8, len: usize, sig: i32) -> ! {
    unsafe os_rt_say(const &tag[0] as unsafe *const u8, 6)
    unsafe os_rt_say(msg as unsafe *const u8, len)
    while true {}
}

ffi "c" fn efi_main(image: unsafe *void, st: unsafe *void) -> usize {
    eval if !defined!(BOOT) {
        uefi_image::exit_boot_services()
    }
    // canonical on no 64-bit translation scheme, so unmapped everywhere
    var p: unsafe *u32 = unsafe (0xdead000000000000 as unsafe *u32)
    return unsafe *p as usize
}
