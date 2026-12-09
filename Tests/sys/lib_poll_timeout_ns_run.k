// sys::poll's timeout is kept to the nanosecond, on each Linux backend: a
// wait of 150 microseconds with nothing pending lasts at least that and,
// at best of 50, well under a millisecond (no rounding up to whole
// milliseconds); 2.5 ms lasts at least 2.5 ms. A short wait that a
// completion ends first leaves nothing behind to end the next wait early.

import sys::error::*
import sys::handle
import sys::pipe
import sys::poll
import sys::poll::Completion
import sys::time

fn run() panic(NetError!) -> i32 {
    eval if defined!(POLL_EPOLL) {
        poll::test_allow_io_uring(false)
    }

    eval if defined!(POLL_TIMERFD) {
        poll::test_allow_epoll_pwait2(false)
    }

    var p = poll::Poller::create()
    if p.test_on_io_uring() {
        say(b"backend: io_uring\n")
    } else {
        say(b"backend: epoll\n")
    }

    var got: [Completion] = []
    var best: u64 = 0xFFFFFFFFFFFFFFFF
    for var i: i32 = 0; i < 50; ++i {
        const t0 = time::monotonic_ns()
        p.wait(&got, 150000)
        const took = time::monotonic_ns() - t0
        if got.size() != 0 { return 10 }
        if took < 150000 { return 11 }
        if took < best { best = took }
    }

    if best >= 900000 { return 12 }

    const t1 = time::monotonic_ns()
    p.wait(&got, 2500000)
    if got.size() != 0 { return 13 }
    if time::monotonic_ns() - t1 < 2500000 { return 14 }

    // the read finishes before the 300 microseconds are up; the next wait
    // still lasts its own 30 ms
    var pp = pipe::create(true)
    var src = poll::Source()
    var rec = poll::Op()
    var storage: [u8; 4]
    var buf: [u8;] = storage[0..4]
    unsafe p.attach(&src, pp.read.raw(), 4)
    unsafe p.submit_read(&src, &rec, &buf, null)
    if handle::write(pp.write.raw(), b"x") != 1 { return 15 }
    var seen: usize = 0
    for var round: i32 = 0; round < 100 && seen == 0; ++round {
        p.wait(&got, 300000)
        seen += got.size()
    }

    if seen != 1 { return 16 }
    const t2 = time::monotonic_ns()
    p.wait(&got, 30000000)
    if got.size() != 0 { return 17 }
    if time::monotonic_ns() - t2 < 30000000 { return 18 }
    unsafe p.detach(&src)
    say(b"ok\n")
    return 0
}

fn say(text: [const u8;]) {
    try { handle::write(handle::stdout(), text) } catch { }
}

fn main() -> i32 {
    try {
        return run()
    } catch {
        return 99
    }
}

// --- lit wiring -----------------------------------------------------------
// The kernel's backend, then epoll (epoll_pwait2 where the kernel has it),
// then epoll with epoll_pwait2 refused, which is the timerfd.
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe %t.epoll.exe %t.timerfd.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys -DKAIRO_SYS_TEST %s -o %t.exe
// RUN: %t.exe | %FileCheck --check-prefix=ANY %s
// RUN: %kairo --sys-dir %t.sys -DKAIRO_SYS_TEST -DPOLL_EPOLL %s -o %t.epoll.exe
// RUN: %t.epoll.exe | %FileCheck --check-prefix=EPOLL %s
// RUN: %kairo --sys-dir %t.sys -DKAIRO_SYS_TEST -DPOLL_EPOLL -DPOLL_TIMERFD %s -o %t.timerfd.exe
// RUN: %t.timerfd.exe | %FileCheck --check-prefix=EPOLL %s
// ANY: backend: {{io_uring|epoll}}
// ANY-NEXT: ok
// EPOLL: backend: epoll
// EPOLL-NEXT: ok
