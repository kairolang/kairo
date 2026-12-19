// A --freestanding UEFI application (no RUN line). efi_main reads a fixed
// array past its end, the os layer's default crash handler reporting it;
// -DFAULT: a load from an address no page maps, which reaches the program's
// @handler(signal) through the vectors the start code installs.

ffi "c" fn os_rt_say(msg: unsafe *const u8, len: usize)

static tag: [u8; 6] = ['m' as u8, 'i' as u8, 'n' as u8, 'e' as u8, ':' as u8, ' ' as u8]

@handler(signal)
@no_warn(SC391W)
fn on_signal(msg: *const u8, len: usize, sig: i32) -> ! {
    unsafe os_rt_say(const &tag[0] as unsafe *const u8, 6)
    unsafe os_rt_say(msg as unsafe *const u8, len)
    while true {}
}

fn pick(i: usize) -> u8 {
    var a: [u8; 2] = [1, 2]
    return a[i]
}

ffi "c" fn efi_main(image: unsafe *void, st: unsafe *void) -> usize {
    eval if defined!(FAULT) {
        // canonical on no 64-bit translation scheme, so unmapped everywhere
        var p: unsafe *u32 = unsafe (0xdead000000000000 as unsafe *u32)
        return unsafe *p as usize
    }

    return pick(5) as usize
}
