// sys::poll's timeout below a millisecond, on Linux and on Windows: a wait
// of 200 microseconds with nothing pending lasts at least that and, at best
// of 50, well under a millisecond. A short wait that a completion ends
// first leaves nothing behind to end the next wait early. On Windows the
// tight bound needs ntdll's wait completion packets (Windows 8); without
// them (Wine) the wait is whole milliseconds, rounded up, and only the
// lower bounds are checked.

import sys::error::*
import sys::handle
import sys::pipe
import sys::poll
import sys::poll::Completion
import sys::time

eval if defined!(_WIN32) {
    import builtin::ctypes::c_wchar
    import os::windows::sys as win

    fn exact() -> bool {
        // "ntdll.dll"
        var name: [u16; 10] = [0x6E, 0x74, 0x64, 0x6C, 0x6C, 0x2E, 0x64, 0x6C, 0x6C, 0]
        const unsafe *nt = unsafe win::GetModuleHandleW((unsafe &name[0]) as unsafe *const c_wchar)
        if nt == &null {
            return false
        }

        return unsafe win::GetProcAddress(nt, "NtAssociateWaitCompletionPacket".c_str()) != &null
    }
} else {
    fn exact() -> bool {
        return true
    }
}

fn run() panic(NetError!) -> i32 {
    const tight = exact()
    if tight {
        say(b"timer: exact\n")
    } else {
        say(b"timer: whole milliseconds\n")
    }

    var p = poll::Poller::create()
    var got: [Completion] = []
    var best: u64 = 0xFFFFFFFFFFFFFFFF
    for var i: i32 = 0; i < 50; ++i {
        const t0 = time::monotonic_ns()
        p.wait(&got, 200000)
        const took = time::monotonic_ns() - t0
        if got.size() != 0 { return 10 }
        if took < 200000 { return 11 }
        if took < best { best = took }
    }

    if tight && best >= 900000 { return 12 }

    // a whole number of milliseconds takes no timer
    const t1 = time::monotonic_ns()
    p.wait(&got, 2000000)
    if got.size() != 0 { return 13 }
    if time::monotonic_ns() - t1 < 2000000 { return 14 }

    // the read finishes before the 300 microseconds are up; the next wait
    // still lasts its own 30.5 ms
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
    p.wait(&got, 30500000)
    if got.size() != 0 { return 17 }
    if time::monotonic_ns() - t2 < 30500000 { return 18 }
    unsafe p.detach(&src)

    // a poller moved keeps its timer
    var q = p
    const t3 = time::monotonic_ns()
    q.wait(&got, 200000)
    if got.size() != 0 { return 19 }
    if time::monotonic_ns() - t3 < 200000 { return 20 }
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
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: timer: exact
// CHECK-NEXT: ok
