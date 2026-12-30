// sys::poll's submit_connect uses the address only during the call: the bytes
// are overwritten before the first wait, as the end of a temporary would
// allow. A second connect on a socket whose first is pending fails at once
// and leaves the first pending; the listener there accepts no more, so the
// first cannot finish. Once on the backend the kernel gives (io_uring where
// the process may use it) and once with io_uring refused, which is epoll.
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe %t.epoll.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys -DKAIRO_SYS_TEST %s -o %t.exe
// RUN: %t.exe | %FileCheck --check-prefix=ANY %s
// RUN: %kairo --sys-dir %t.sys -DKAIRO_SYS_TEST -DPOLL_EPOLL %s -o %t.epoll.exe
// RUN: %t.epoll.exe | %FileCheck --check-prefix=EPOLL %s
// ANY: backend: {{io_uring|epoll}}
// ANY-NEXT: overwritten address: connected
// ANY-NEXT: second connect: failed at once
// ANY-NEXT: first connect: cancelled
// EPOLL: backend: epoll
// EPOLL-NEXT: overwritten address: connected
// EPOLL-NEXT: second connect: failed at once
// EPOLL-NEXT: first connect: cancelled

import std
import sys::error::*
import sys::net
import sys::net::OsAddr
import sys::net::SocketAddr
import sys::poll
import sys::poll::Completion

// Waits until a completion comes, for at most two seconds, and says what it
// is: 1 connected, 2 failed, 3 cancelled, 0 none. `got_op` gets its Op.
fn next(@inout p: poll::Poller, @inout got_op: usize) panic(NetError!) -> i32 {
    var got: [Completion] = []
    for var round: i32 = 0; round < 40; ++round {
        p.wait(&got, 50000000)
        for const done in got {
            match done {
                case .Finished(const key, const token, const bytes) {
                    got_op = token
                    return 1
                } case .Failed(const key, const token, const error) {
                    got_op = token
                    return 2
                } case .Cancelled(const key, const token) {
                    got_op = token
                    return 3
                }
                default { }
            }
        }
    }

    return 0
}

fn run() panic(NetError!) -> i32 {
    eval if defined!(POLL_EPOLL) {
        poll::test_allow_io_uring(false)
    }

    var p = poll::Poller::create()
    if p.test_on_io_uring() {
        std::println("backend: io_uring")
    } else {
        std::println("backend: epoll")
    }

    const any? = SocketAddr::parse("127.0.0.1:0")
    if any == null {
        return 10
    }

    var listener = net::open(net::Family::V4, net::Kind::Stream)
    net::bind(listener.raw(), OsAddr::of(any))
    // room for one connection nobody takes: the next one stays pending
    net::listen(listener.raw(), 0)
    var here: OsAddr
    net::local_addr(listener.raw(), &here)

    var first  = net::open(net::Family::V4, net::Kind::Stream)
    var second = net::open(net::Family::V4, net::Kind::Stream)
    var src1   = poll::Source()
    var src2   = poll::Source()
    var rec1   = poll::Op()
    var rec2   = poll::Op()
    var rec3   = poll::Op()
    unsafe p.attach(&src1, first.raw(), 1)
    unsafe p.attach(&src2, second.raw(), 2)
    var tok: usize = 0

    var to: OsAddr
    net::local_addr(listener.raw(), &to)
    unsafe p.submit_connect(&src1, &rec1, to.bytes())
    var room = to.space()
    for var i: usize = 0; i < room.size(); ++i {
        room[i] = 0xAA
    }

    if next(&p, &tok) == 1 {
        std::println("overwritten address: connected")
    } else {
        std::println("overwritten address: not connected")
    }

    unsafe p.submit_connect(&src2, &rec2, here.bytes())
    unsafe p.submit_connect(&src2, &rec3, here.bytes())
    const what = next(&p, &tok)
    const late = (unsafe &rec3) as usize
    if what == 2 && tok == late {
        std::println("second connect: failed at once")
    } else {
        std::println(f"second connect: {what}")
        return 11
    }

    unsafe p.cancel(&src2, &rec2)
    if next(&p, &tok) == 3 {
        std::println("first connect: cancelled")
    } else {
        std::println("first connect: not cancelled")
    }

    unsafe p.detach(&src1)
    unsafe p.detach(&src2)
    return 0
}

fn main() -> i32 {
    try {
        return run()
    } catch {
        return 99
    }
}
