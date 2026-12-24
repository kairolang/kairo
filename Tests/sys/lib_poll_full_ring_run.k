// sys::poll with more completions than the io_uring completion ring holds:
// 1000 one-byte reads of a pipe that has the bytes finish with no `wait` in
// between, past the ring's 512 completion slots. A submit then still goes
// through, an exit watch taken back still returns, and every read is
// reported once through a list with room for 8. On epoll the same reads
// finish at submit.

eval if defined!(__linux__) {
    import os::linux::libc as linux_libc
    import os::linux::sys as linux_sys
    import os::posix::libc as posix_libc
    import os::posix::misc as posix_misc
    import os::posix::types as posix_types
}
import std::ctypes::c_char
import sys::error::*
import sys::handle
import sys::handle::RawHandle
import sys::pipe
import sys::poll
import sys::poll::Completion

eval READS: usize = 1000

// Starts `sh -c <script>`; its process id, or -1.
fn start_sh(script: string) unsafe -> i32 {
    const sc = script.c_str()
    var argv: [unsafe *c_char; 4]
    argv[0] = unsafe ("sh".c_ptr() as unsafe *const c_char as unsafe *c_char)
    argv[1] = unsafe ("-c".c_ptr() as unsafe *const c_char as unsafe *c_char)
    argv[2] = sc.c_ptr() as unsafe *const c_char as unsafe *c_char
    argv[3] = &null
    var pid: posix_types::PidT = 0
    if posix_libc::posix_spawnp(
        &pid as unsafe *posix_types::PidT,
        "sh".c_str(),
        &null,
        &null,
        &argv[0] as unsafe *const unsafe *c_char,
        linux_libc::environ() as unsafe *const unsafe *c_char,
    ) != 0 {
        return -1
    }

    return pid
}

fn run() panic(NetError!) -> i32 {
    eval if defined!(POLL_EPOLL) {
        poll::test_allow_io_uring(false)
    }

    var p = poll::Poller::create()
    if p.test_on_io_uring() {
        say(b"backend: io_uring\n")
    } else {
        say(b"backend: epoll\n")
    }

    var pp = pipe::create(true)
    var text: [u8; 1000]
    var seen: [u8; 1000]
    for var i: usize = 0; i < READS; ++i {
        text[i] = (0x61 + i % 26) as u8
        seen[i] = 0
    }

    if handle::write(pp.write.raw(), text[0..READS]) != READS { return 10 }

    var src = poll::Source()
    var ops: [poll::Op; 1000]
    unsafe p.attach(&src, pp.read.raw(), 3)
    for var i: usize = 0; i < READS; ++i {
        var into: [u8;] = seen[i..i + 1]
        unsafe p.submit_read(&src, &ops[i], &into, null)
    }

    // the watch's request and its cancel go in behind the reads
    const slow = unsafe start_sh("sleep 30")
    if slow < 0 { return 11 }
    const slow_fd = unsafe linux_sys::pidfd_open(slow, 0)
    if slow_fd < 0 { return 12 }
    var watch = poll::Source()
    unsafe p.watch_exit(&watch, RawHandle { value: slow_fd }, 9)
    unsafe p.detach(&watch)
    var status: i32 = 0
    unsafe linux_sys::kill(slow, posix_misc::SIGKILL)
    unsafe linux_sys::wait4(slow, unsafe &status, 0, &null)
    unsafe linux_sys::close(slow_fd as i32)

    var got: [Completion] = []
    got.reserve(8)
    var finished: usize = 0
    var other:    usize = 0
    var tokens:   usize = 0
    for var round: i32 = 0; round < 1000 && finished + other < READS; ++round {
        p.wait(&got, 50000000)
        if got.size() > 8 { return 13 }
        for const done in got {
            match done {
                case .Finished(const key, const token, const bytes) {
                    if key != 3 || bytes != 1 { return 14 }
                    finished += 1
                    tokens += token - (unsafe &ops[0]) as usize
                }
                case .Failed(const key, const token, const error) { other += 1 }
                case .Cancelled(const key, const token) { other += 1 }
                case .ChildExited(const key) { other += 1 }
            }
        }
    }

    if finished != READS || other != 0 { return 15 }
    // each Op once: the offsets of 0..999 Ops add up to 999 * 1000 / 2 of them
    if tokens != (READS - 1) * READS / 2 * ((unsafe &ops[1]) as usize - (unsafe &ops[0]) as usize) { return 16 }
    for var i: usize = 0; i < READS; ++i {
        if seen[i] != text[i] { return 17 }
    }

    // nothing more comes: not the watch taken back, not a read twice
    p.wait(&got, 20000000)
    if got.size() != 0 { return 18 }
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
// A poller that loses track of the full ring sleeps for a completion the
// ring has no room for: `timeout` ends that run.
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe %t.epoll.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys -DKAIRO_SYS_TEST %s -o %t.exe
// RUN: timeout 60 %t.exe | %FileCheck --check-prefix=ANY %s
// RUN: %kairo --sys-dir %t.sys -DKAIRO_SYS_TEST -DPOLL_EPOLL %s -o %t.epoll.exe
// RUN: timeout 60 %t.epoll.exe | %FileCheck --check-prefix=EPOLL %s
// ANY: backend: {{io_uring|epoll}}
// ANY-NEXT: ok
// EPOLL: backend: epoll
// EPOLL-NEXT: ok
