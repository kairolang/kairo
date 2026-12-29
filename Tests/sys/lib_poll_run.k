// sys::poll on the host, once on the backend the kernel gives (io_uring where
// the process may use it) and once with io_uring refused, which is epoll:
// a pipe read that completes when bytes come and at the end of input, a wait
// that ends at its time and one ended by wake, a child's exit, 150 reads and
// 150 writes in flight at once (more than the ring holds), a cancel, a write
// to a handle that is never polled, a failed write as a completion, and the
// two calls that do not wait.

eval if defined!(__linux__) {
    import os::linux::libc as linux_libc
    import os::linux::sys as linux_sys
    import os::posix::libc as posix_libc
    import os::posix::misc as posix_misc
    import os::posix::types as posix_types
}
import std::ctypes::c_char
import sys::args
import sys::error::*
import sys::fs
import sys::handle
import sys::handle::RawHandle
import sys::os_str::*
import sys::pipe
import sys::poll
import sys::poll::Completion
import sys::process
import sys::signal
import sys::time

// what a run of completions said
struct Tally {
    var finished:  usize = 0
    var bytes:     usize = 0
    var cancelled: usize = 0
    var failed:    usize = 0
    var exited:    usize = 0
    var keys:      usize = 0
    var token:     usize = 0
    var kind:      ErrorKind = ErrorKind::Other
}

// Waits until `want` completions have come; false when they do not within
// ten seconds.
fn gather(@inout p: poll::Poller, @inout t: Tally, want: usize) panic(NetError!) -> bool {
    var got: [Completion] = []
    var seen: usize = 0
    for var round: i32 = 0; round < 200 && seen < want; ++round {
        p.wait(&got, 50000000)
        for const done in got {
            seen += 1
            match done {
                case .Finished(const key, const token, const bytes) {
                    t.finished += 1
                    t.bytes += bytes
                    t.keys += key
                    t.token = token
                }
                case .Failed(const key, const token, const error) {
                    t.failed += 1
                    t.keys += key
                    t.kind = error.kind
                    try {
                        raise_io(error)
                    } catch e: IoError {
                        if e.kind != error.kind { t.failed += 100 }
                    } catch {
                        t.failed += 100
                    }
                }
                case .Cancelled(const key, const token) {
                    t.cancelled += 1
                    t.keys += key
                }
                case .ChildExited(const key) {
                    t.exited += 1
                    t.keys += key
                }
            }
        }
    }

    return seen == want
}

fn pipe_read(@inout p: poll::Poller) panic(NetError!) -> i32 {
    var pp = pipe::create(true)
    var src = poll::Source()
    var rec = poll::Op()
    var storage: [u8; 16]
    var buf: [u8;] = storage[0..16]
    var got: [Completion] = []
    unsafe p.attach(&src, pp.read.raw(), 11)
    unsafe p.submit_read(&src, &rec, &buf, null)
    // nothing written yet: the read stays pending
    p.wait(&got, 5000000)
    if got.size() != 0 { return 10 }
    if handle::write(pp.write.raw(), b"hello") != 5 { return 11 }
    var t: Tally
    if !gather(&p, &t, 1) { return 12 }
    if t.finished != 1 || t.bytes != 5 || t.keys != 11 { return 13 }
    if t.token != (unsafe &rec) as usize { return 14 }
    if storage[0] != 0x68 || storage[4] != 0x6F { return 15 }

    // the write end closed: the next read finishes with no bytes
    handle::close(pp.write)
    unsafe p.submit_read(&src, &rec, &buf, null)
    var end: Tally
    if !gather(&p, &end, 1) { return 16 }
    if end.finished != 1 || end.bytes != 0 { return 17 }
    unsafe p.detach(&src)
    return 0
}

fn timer(@inout p: poll::Poller) panic(NetError!) -> i32 {
    var got: [Completion] = []
    const t0 = time::monotonic_ns()
    p.wait(&got, 30000000)
    const took = time::monotonic_ns() - t0
    if got.size() != 0 { return 20 }
    if took < 30000000 || took > 5000000000 { return 21 }

    // a wake ends a wait that would last ten seconds, with nothing
    p.wake()
    const t1 = time::monotonic_ns()
    p.wait(&got, 10000000000)
    if got.size() != 0 { return 22 }
    if time::monotonic_ns() - t1 > 5000000000 { return 23 }
    return 0
}

eval if defined!(_WIN32) {
// A process is the program itself started again, by its first argument.
fn start_self(mode: string) -> process::Child? {
    try {
        const me = process::exe_path()
        const mode_args: [OsStr; 1] = [OsStr::of(mode)]
        return process::start(process::Command { program: me.as_os_str(), args: mode_args[0..1], env: null, cwd: null })
    } catch {
        return null
    }
}

fn child(@inout p: poll::Poller) panic(NetError!) -> i32 {
    var c? = start_self("exit3")
    if c == null { return 30 }
    var src = poll::Source()
    unsafe p.watch_exit(&src, c.handle(), 77)
    var t: Tally
    if !gather(&p, &t, 1) { return 32 }
    if t.exited != 1 || t.keys != 77 { return 33 }
    // the watch reaps nothing: the status is still there to take
    try {
        match c.wait() {
            case .Exited(var code) { if code != 3 { return 35 } }
            default { return 34 }
        }
    } catch {
        return 34
    }
    unsafe p.detach(&src)

    // a watch taken back while the child still runs reports nothing after
    var slow? = start_self("sleep")
    if slow == null { return 36 }
    var watch = poll::Source()
    unsafe p.watch_exit(&watch, slow.handle(), 78)
    unsafe p.detach(&watch)
    try { slow.kill() } catch { return 37 }
    try { slow.wait() } catch { return 37 }
    var got: [Completion] = []
    p.wait(&got, 20000000)
    if got.size() != 0 { return 38 }
    return 0
}
} else {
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

fn child(@inout p: poll::Poller) panic(NetError!) -> i32 {
    const pid = unsafe start_sh("exit 3")
    if pid < 0 { return 30 }
    const fd = unsafe linux_sys::pidfd_open(pid, 0)
    if fd < 0 { return 31 }
    var src = poll::Source()
    unsafe p.watch_exit(&src, RawHandle { value: fd }, 77)
    var t: Tally
    if !gather(&p, &t, 1) { return 32 }
    if t.exited != 1 || t.keys != 77 { return 33 }
    // the watch reaps nothing: the status is still there to take
    var status: i32 = 0
    if unsafe linux_sys::wait4(pid, unsafe &status, 0, &null) != pid as isize { return 34 }
    if !posix_types::wifexited(status) || posix_types::wexitstatus(status) != 3 { return 35 }
    unsafe p.detach(&src)
    unsafe linux_sys::close(fd as i32)

    // a watch taken back while the child still runs reports nothing after
    const slow = unsafe start_sh("sleep 30")
    if slow < 0 { return 36 }
    const slow_fd = unsafe linux_sys::pidfd_open(slow, 0)
    if slow_fd < 0 { return 37 }
    var watch = poll::Source()
    unsafe p.watch_exit(&watch, RawHandle { value: slow_fd }, 78)
    unsafe p.detach(&watch)
    unsafe linux_sys::kill(slow, posix_misc::SIGKILL)
    unsafe linux_sys::wait4(slow, unsafe &status, 0, &null)
    var got: [Completion] = []
    p.wait(&got, 20000000)
    if got.size() != 0 { return 38 }
    unsafe linux_sys::close(slow_fd as i32)
    return 0
}
}

eval PIPES: usize = 150

fn many(@inout p: poll::Poller) panic(NetError!) -> i32 {
    var pipes: [pipe::Pipe] = []
    var rsrc: [poll::Source; 150]
    var wsrc: [poll::Source; 150]
    var rops: [poll::Op; 150]
    var wops: [poll::Op; 150]
    var bytes: [u8; 150]
    var seen: [u8; 150]
    for var i: usize = 0; i < PIPES; ++i {
        pipes.push(pipe::create(true))
        bytes[i] = (i % 251) as u8
        seen[i] = 0xFF
    }

    // every read is in flight before the first write; the 300 requests are
    // more than the ring's 256 slots, so a submit has to hand some over
    for var i: usize = 0; i < PIPES; ++i {
        unsafe p.attach(&rsrc[i], pipes[i].read.raw(), 1)
        unsafe p.attach(&wsrc[i], pipes[i].write.raw(), 1000)
        var into: [u8;] = seen[i..i + 1]
        unsafe p.submit_read(&rsrc[i], &rops[i], &into, null)
    }

    for var i: usize = 0; i < PIPES; ++i {
        unsafe p.submit_write(&wsrc[i], &wops[i], bytes[i..i + 1], null)
    }

    var t: Tally
    if !gather(&p, &t, 2 * PIPES) { return 40 }
    if t.finished != 2 * PIPES || t.bytes != 2 * PIPES || t.keys != PIPES * 1001 { return 41 }
    for var i: usize = 0; i < PIPES; ++i {
        if seen[i] != bytes[i] { return 42 }
        unsafe p.detach(&rsrc[i])
        unsafe p.detach(&wsrc[i])
    }

    return 0
}

fn cancel(@inout p: poll::Poller) panic(NetError!) -> i32 {
    var pp = pipe::create(true)
    var src = poll::Source()
    var rec = poll::Op()
    var storage: [u8; 4]
    var buf: [u8;] = storage[0..4]
    unsafe p.attach(&src, pp.read.raw(), 5)
    unsafe p.submit_read(&src, &rec, &buf, null)
    unsafe p.cancel(&src, &rec)
    var t: Tally
    if !gather(&p, &t, 1) { return 50 }
    if t.cancelled != 1 || t.keys != 5 { return 51 }
    // cancelling what is not pending does nothing, and the Op serves again
    unsafe p.cancel(&src, &rec)
    if handle::write(pp.write.raw(), b"ab") != 2 { return 52 }
    unsafe p.submit_read(&src, &rec, &buf, null)
    var again: Tally
    if !gather(&p, &again, 1) { return 53 }
    if again.finished != 1 || again.bytes != 2 { return 54 }
    unsafe p.detach(&src)
    return 0
}

// /dev/null is a handle epoll refuses: its Ops finish without an event. On
// Windows the null device is that handle, opened for overlapped I/O.
fn unpolled(@inout p: poll::Poller) panic(NetError!) -> i32 {
    eval if defined!(_WIN32) {
        const null_name = "NUL"
        const overlapped = true
    } else {
        const null_name = "/dev/null"
        const overlapped = false
    }
    var h = fs::open(OsStr::of(null_name), fs::OpenOptions { write: true, overlapped: overlapped })
    var src = poll::Source()
    var rec = poll::Op()
    unsafe p.attach(&src, h.raw(), 6)
    unsafe p.submit_write(&src, &rec, b"abc", null)
    var t: Tally
    if !gather(&p, &t, 1) { return 61 }
    if t.finished != 1 || t.bytes != 3 || t.keys != 6 { return 62 }
    unsafe p.detach(&src)
    return 0
}

// A write to a pipe nobody reads fails as a completion, not as a raise.
fn broken(@inout p: poll::Poller) panic(NetError!) -> i32 {
    eval if !defined!(_WIN32) {
        try { signal::ignore(signal::Signal::Pipe) } catch { return 70 }
    }
    var pp = pipe::create(true)
    var src = poll::Source()
    var rec = poll::Op()
    handle::close(pp.read)
    unsafe p.attach(&src, pp.write.raw(), 8)
    unsafe p.submit_write(&src, &rec, b"lost", null)
    var t: Tally
    if !gather(&p, &t, 1) { return 71 }
    if t.failed != 1 || t.keys != 8 || t.kind != ErrorKind::BrokenPipe { return 72 }
    unsafe p.detach(&src)
    return 0
}

fn at_once() panic(NetError!) -> i32 {
    var pp = pipe::create(true)
    var storage: [u8; 8]
    var buf: [u8;] = storage[0..8]
    const none: usize? = poll::read_nonblocking(pp.read.raw(), &buf)
    if none != null { return 81 }
    const put: usize? = poll::write_nonblocking(pp.write.raw(), b"xyz")
    if put == null || put != 3 { return 82 }
    const took: usize? = poll::read_nonblocking(pp.read.raw(), &buf)
    if took == null || took != 3 || storage[2] != 0x7A { return 83 }
    handle::close(pp.write)
    const end: usize? = poll::read_nonblocking(pp.read.raw(), &buf)
    if end == null || end != 0 { return 84 }
    return 0
}

fn say(text: [const u8;]) {
    try { handle::write(handle::stdout(), text) } catch { }
}

fn run() panic(NetError!) -> i32 {
    eval if defined!(POLL_EPOLL) {
        poll::test_allow_io_uring(false)
    }

    var p = poll::Poller::create()
    eval if defined!(_WIN32) {
        say(b"backend: os\n")
    } else {
        if p.test_on_io_uring() {
            say(b"backend: io_uring\n")
        } else {
            say(b"backend: epoll\n")
        }
    }

    var r = pipe_read(&p)
    if r == 0 { r = timer(&p) }
    if r == 0 { r = child(&p) }
    if r == 0 { r = many(&p) }
    if r == 0 { r = cancel(&p) }
    if r == 0 { r = unpolled(&p) }
    if r == 0 { r = broken(&p) }
    if r == 0 { r = at_once() }
    if r == 0 { say(b"ok\n") }
    return r
}

fn main() -> i32 {
    eval if defined!(_WIN32) {
        // started again by child(): the exit code the watch is for, or a sleep until killed
        const mode: OsStr? = args::get(1)
        if mode != null {
            if mode.bytes()[0] == 0x73 {
                time::sleep_ns(60000000000)
                return 1
            }

            return 3
        }
    }

    try {
        return run()
    } catch {
        return 99
    }
}

// --- lit wiring -----------------------------------------------------------
// The first run takes io_uring when this machine's kernel has it and no
// sandbox forbids it, else the probe answers no and the same cases run on
// epoll; the second run is epoll by the test hook.
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe %t.epoll.exe
// RUN: python3 %S/../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys -DKAIRO_SYS_TEST %s -o %t.exe
// RUN: %t.exe | %FileCheck --check-prefix=ANY %s
// RUN: %kairo --sys-dir %t.sys -DKAIRO_SYS_TEST -DPOLL_EPOLL %s -o %t.epoll.exe
// RUN: %t.epoll.exe | %FileCheck --check-prefix=EPOLL %s
// ANY: backend: {{io_uring|epoll}}
// ANY-NEXT: ok
// EPOLL: backend: epoll
// EPOLL-NEXT: ok
