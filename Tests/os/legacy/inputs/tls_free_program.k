// Shared by the --freestanding thread-local run tests (no RUN line): a
// program with no prelude whose thread globals the entry's start code
// (free_start.c, or uefi_start.c on aarch64, riscv64 and loongarch64 UEFI)
// gives a block: an initialized one keeps its value and its writes, a
// zero-filled one reads zero. It prints "tls free: 42 84".

thread counter: u32 = 41
thread zeroed: u32 = 0

ffi "c" fn os_rt_say(msg: unsafe *const u8, len: usize)

static tag: [u8; 10] = ['t' as u8, 'l' as u8, 's' as u8, ' ' as u8, 'f' as u8, 'r' as u8, 'e' as u8, 'e' as u8, ':' as u8, ' ' as u8]

fn put(n: u32, last: u8) {
    var buf: [u8; 24]
    var i: usize = 23
    buf[23] = last
    var v = n
    while true {
        i -= 1
        buf[i] = (48 + v % 10) as u8
        v /= 10
        if v == 0 {
            break
        }
    }

    unsafe os_rt_say(const &buf[i] as unsafe *const u8, 24 - i)
}

fn report() {
    counter += 1
    zeroed += counter * 2
    unsafe os_rt_say(const &tag[0] as unsafe *const u8, 10)
    put(counter, ' ' as u8)
    put(zeroed, '\n' as u8)
}

eval if defined!(__UEFI__) {
    ffi "c" fn efi_main(image: unsafe *void, st: unsafe *void) -> usize {
        report()
        return 0
    }
} else {
    fn main() -> i32 {
        report()
        return 0
    }
}
