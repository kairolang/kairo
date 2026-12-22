// Shared by the static first call tests of Tests/os (no RUN line). -D picks
// the case.
//   (none)   8 threads call a function whose static is not built yet; the
//            initialiser holds the guard until all of them have arrived
//   RECURSE  an initialiser that reaches its own static

import sys::error::*
import sys::osthread

ffi "c" fn os_rt_say(msg: *const u8, len: usize)

fn say(s: string) {
    var t = s + "\n"
    unsafe os_rt_say(t.data(), t.size())
}

var runs:    u32 = 0
var arrived: u32 = 0
var wrong:   u32 = 0

fn build() -> u32 {
    __builtin_atomic_fetch_add(&runs, 1, MemoryOrder::Relaxed)
    while __builtin_atomic_load(const &arrived, MemoryOrder::Acquire) < 8 {
        osthread::yield_now()
    }

    // the others are on their way into the guard
    for var i: u32 = 0; i < 1000; ++i {
        osthread::yield_now()
    }

    return 42
}

fn get() -> u32 {
    static v: u32 = build()
    return v
}

fn caller(arg: unsafe *void) {
    __builtin_atomic_fetch_add(&arrived, 1, MemoryOrder::Release)
    if get() != 42 {
        __builtin_atomic_fetch_add(&wrong, 1, MemoryOrder::Relaxed)
    }
}

fn again(n: u32) -> u32 {
    static v: u32 = if (n < 1) => (again(n + 1)) else => n
    return v
}

fn run() panic(SpawnError!) {
    var ts: [osthread::Thread]
    for var k: usize = 0; k < 8; ++k {
        ts.push(unsafe osthread::create(caller, &null, osthread::Options {}))
    }

    while ts.size() > 0 {
        var t? = ts.pop()
        if t != null {
            osthread::join(t)
        }
    }

    say(f"first call: ran {runs}, wrong {wrong}")
}

fn main() -> i32 {
    eval if defined!(RECURSE) {
        say("first call: recursing")
        say(f"first call: returned {again(0)}")
    } else {
        try {
            run()
        } catch {
            say("first call: create failed")
        }
    }

    say("first call: done")
    return 0
}
