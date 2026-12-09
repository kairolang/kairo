// sys::poll with more handles than one OS wait call takes (64 on Windows'
// wait functions): 100 pipe reads in flight, the bytes written in reverse
// order of attach, and every read is reported in the first waits with room
// for all of them, none held back for later. Then read_nonblocking, which on
// Windows waits on an event of its thread, used again on the same thread
// and from a second thread.

import sys::error::*
import sys::handle
import sys::osthread
import sys::pipe
import sys::poll
import sys::poll::Completion

eval PIPES: usize = 100

// Reads what a pipe has now from a second thread: 1 when it read the one
// byte there.
var other_got: usize = 0

fn other(arg: unsafe *void) unsafe {
    const unsafe *h = arg as unsafe *handle::RawHandle
    var storage: [u8; 4]
    var buf: [u8;] = storage[0..4]
    try {
        const n: usize? = poll::read_nonblocking(*h, &buf)
        if n != null && n == 1 && storage[0] == 0x71 {
            other_got = 1
        }
    } catch {
    }
}

fn run() panic(NetError!) -> i32 {
    var p = poll::Poller::create()
    var pipes: [pipe::Pipe] = []
    var srcs: [poll::Source; 100]
    var ops:  [poll::Op; 100]
    var seen: [u8; 100]
    for var i: usize = 0; i < PIPES; ++i {
        pipes.push(pipe::create(true))
        seen[i] = 0
    }

    for var i: usize = 0; i < PIPES; ++i {
        unsafe p.attach(&srcs[i], pipes[i].read.raw(), i)
        var into: [u8;] = seen[i..i + 1]
        unsafe p.submit_read(&srcs[i], &ops[i], &into, null)
    }

    for var i: usize = PIPES; i > 0; --i {
        const b: [u8; 1] = [(i - 1) as u8]
        if handle::write(pipes[i - 1].write.raw(), b[0..1]) != 1 { return 10 }
    }

    var got: [Completion] = []
    got.reserve(2 * PIPES)
    var keys: usize = 0
    var finished: usize = 0
    for var round: i32 = 0; round < 200 && finished < PIPES; ++round {
        p.wait(&got, 50000000)
        for const done in got {
            match done {
                case .Finished(const key, const token, const bytes) {
                    finished += 1
                    keys += key
                }
                case .Failed(const key, const token, const error) { return 11 }
                case .Cancelled(const key, const token) { return 12 }
                case .ChildExited(const key) { return 13 }
            }
        }
    }

    if finished != PIPES || keys != PIPES * (PIPES - 1) / 2 { return 14 }
    for var i: usize = 0; i < PIPES; ++i {
        if seen[i] != i as u8 { return 15 }
        unsafe p.detach(&srcs[i])
    }

    // the same thread's event serves each call
    var storage: [u8; 4]
    var buf: [u8;] = storage[0..4]
    for var i: i32 = 0; i < 3; ++i {
        const none: usize? = poll::read_nonblocking(pipes[0].read.raw(), &buf)
        if none != null { return 16 }
        if handle::write(pipes[0].write.raw(), b"z") != 1 { return 17 }
        const one: usize? = poll::read_nonblocking(pipes[0].read.raw(), &buf)
        if one == null || one != 1 || storage[0] != 0x7A { return 18 }
    }

    // and a second thread has one of its own
    if handle::write(pipes[1].write.raw(), b"q") != 1 { return 19 }
    var h = pipes[1].read.raw()
    var t = unsafe osthread::create(other, unsafe (&h as unsafe *void), osthread::Options {})
    osthread::join(t)
    if other_got != 1 { return 20 }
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
// On the host, then as a Windows program under Wine where Wine runs.
// REQUIRES: shell, host-linux
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys %s -o %t/many.exe
// RUN: %t/many.exe | %FileCheck %s
// CHECK: ok
