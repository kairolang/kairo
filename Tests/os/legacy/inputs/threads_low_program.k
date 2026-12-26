// Threads on four cores from an image below 1 MiB (no RUN line;
// threads_low_run.k builds it, linked at 0x10000): 4 threads spin until each
// core has run one. (threads_low.c prints, and pads the image)

import sys::osthread

ffi "c" {
    fn low_done()
    fn os_thread_core() -> u32
}

var seen: [u32; 4]

fn until_four(arg: unsafe *void) {
    var n: u32 = 0
    while n < 4 {
        const id = unsafe os_thread_core()
        if id < 4 {
            __builtin_atomic_store(&seen[id as usize], 1, MemoryOrder::Relaxed)
        }

        n = 0
        for var i: usize = 0; i < 4; ++i {
            n += __builtin_atomic_load(const &seen[i], MemoryOrder::Relaxed)
        }
    }
}

fn main() -> i32 {
    try {
        var ts: [osthread::Thread]
        for var k: u32 = 0; k < 4; ++k {
            ts.push(unsafe osthread::create(until_four, &null, osthread::Options {}))
        }

        while ts.size() > 0 {
            var t? = ts.pop()
            if t != null {
                osthread::join(t)
            }
        }

        unsafe low_done()
    } catch { }

    return 0
}
