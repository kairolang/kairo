// Shared by the early-crash tests of the targets with no OS (no RUN line):
// a thread-local block bigger than the machine's memory, so the start code
// crashes while it gives the main thread its block, before this runtime's
// thread register is set. The crash is reported, and main never runs.

thread big: [u8; 67108864]

ffi "c" {
    fn os_rt_say(msg: *const u8, len: usize)
}

fn main() -> i32 {
    big[0] = 1
    var t = "tls too big: main ran\n"
    unsafe os_rt_say(t.data(), t.size())
    return big[0] as i32
}
