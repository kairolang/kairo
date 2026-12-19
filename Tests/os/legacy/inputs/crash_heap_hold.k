// Shared by the heap-lock crash tests (no RUN line): one thread stops inside
// StaticHeap holding the heap's lock (inputs/crash_heap_hold.c), then another
// crashes. The @handler(crash) asks the heap for memory, which needs that lock:
// the crash owner's way in must not wait for a holder that never runs again,
// and a thread that takes the lock after the owner kept it must not use the
// heap. The handler prints what the heap gave it.

import sys::osthread

ffi "c" {
    fn os_rt_say(msg: *const u8, len: usize)
    fn threads_heap_install()
    fn threads_heap_hold()
    fn threads_heap_held() -> u32
    fn threads_heap_probe() -> i32
}

fn say(s: string) {
    var t = s + "\n"
    unsafe os_rt_say(t.data(), t.size())
}

fn say_raw(s: *const u8, len: usize) {
    unsafe os_rt_say(s, len)
}

@handler(crash)
@no_warn(SC391W)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    var a = "heap crash: handler entered\n"
    say_raw(a.data(), a.size())
    if unsafe threads_heap_probe() != 0 {
        var b = "heap crash: owner got pages\n"
        say_raw(b.data(), b.size())
    } else {
        var b = "heap crash: owner got none\n"
        say_raw(b.data(), b.size())
    }

    var e = "heap crash: end\n"
    say_raw(e.data(), e.size())
    while true { }
}

fn holder(arg: unsafe *void) {
    unsafe threads_heap_hold()
}

fn crasher(arg: unsafe *void) {
    crash!("boom")
}

fn run() {
    try {
        unsafe threads_heap_install()
        var h = unsafe osthread::create(holder, &null, osthread::Options {})
        while unsafe threads_heap_held() == 0 {
            osthread::yield_now()
        }

        say("heap crash: holder stopped inside the heap")
        var a = unsafe osthread::create(crasher, &null, osthread::Options {})
        osthread::join(a)
        osthread::join(h)
    } catch {
        say("heap crash: create failed")
    }
}

fn main() -> i32 {
    run()
    return 0
}
