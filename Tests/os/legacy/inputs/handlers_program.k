// Shared by the handler run tests of the targets with no OS (no RUN line):
// a program whose @handler(crash) and @handler(signal) print what they get
// through the runtime's serial writer (Lib/os/include/x86_rt.c) and stop.
// The entry is efi_main on UEFI, main on the BIOS targets. -D picks the
// end: a crash! (none), a divide by zero in C (DE), ud2 (UD).

ffi "c" {
    fn fault_divide(n: i32) -> i32
    fn os_x86_say(msg: unsafe *const u8, len: usize)
}

fn say(msg: *const u8, len: usize) {
    unsafe os_x86_say(msg as unsafe *const u8, len)
}

fn say_num(n: i32) {
    var d: [u8; 4] = [0, 0, 0, 0]
    var k: usize = 4
    var v = n
    while k > 1 && (k == 4 || v != 0) {
        k -= 1
        d[k] = (0x30 + v % 10) as u8
        v /= 10
    }

    say(&d[k], 4 - k)
}

fn halt() -> ! {
    while true {}
}

@handler(crash)
@no_warn(SC391W)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    var t = "crash handler: "
    say(t.data(), t.size())
    say(msg, len)
    var c = " code "
    say(c.data(), c.size())
    say_num(code)
    halt()
}

@handler(signal)
@no_warn(SC391W)
fn on_signal(msg: *const u8, len: usize, signal: i32) -> ! {
    var t = "signal handler: "
    say(t.data(), t.size())
    say(msg, len)
    var s = " signal "
    say(s.data(), s.size())
    say_num(signal)
    halt()
}

fn run() -> i32 {
    eval if defined!(DE) {
        return unsafe fault_divide(1)
    }

    eval if defined!(UD) {
        __builtin_trap()
    }

    crash!("boom")
}

eval if defined!(__UEFI__) {
    ffi "c" fn efi_main(image: unsafe *void, st: unsafe *void) -> usize {
        return run() as usize
    }
} else {
    fn main() -> i32 {
        return run()
    }
}
