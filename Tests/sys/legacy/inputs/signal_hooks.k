// The @handler(signal) of the sys::signal default-action run tests (no RUN line): given
// beside signal_default.k, it prints what it gets through the runtime's serial writer
// (Lib/os/include/x86_rt.c) and stops.

ffi "c" fn os_x86_say(msg: unsafe *const u8, len: usize)

fn say_num(n: i32) {
    var d: [u8; 4] = [0, 0, 0, 0]
    var k: usize = 4
    var v = n
    while k > 1 && (k == 4 || v != 0) {
        k -= 1
        d[k] = (0x30 + v % 10) as u8
        v /= 10
    }

    unsafe os_x86_say(&d[k] as unsafe *const u8, 4 - k)
}

@handler(signal)
@no_warn(SC391W)
fn on_signal(msg: *const u8, len: usize, signal: i32) -> ! {
    var t = "signal handler: "
    unsafe os_x86_say(t.data() as unsafe *const u8, t.size())
    unsafe os_x86_say(msg as unsafe *const u8, len)
    var s = " signal "
    unsafe os_x86_say(s.data() as unsafe *const u8, s.size())
    say_num(signal)
    while true {}
}
