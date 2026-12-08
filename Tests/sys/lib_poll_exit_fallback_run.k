// The child-exit watch of sys::poll on a Linux kernel before 5.3, forced
// by the test hook that says the kernel has no pollable pidfd: the poller
// is epoll, a started child is known by its pid (Child::handle is -1, and
// exit_watch gives the pid), its exit arrives through SIGCHLD as
// ChildExited and leaves the status for wait to take; a child that ended
// before the watch began is reported too, and a watch detached early
// reports nothing. Two pollers on two threads, each waiting with a
// timeout of ten seconds for its own child, are both woken by SIGCHLD:
// each sees its child's end within a second of it.

import sys::args
import sys::error::*
import sys::handle
import sys::os_str::*
import sys::osthread
import sys::poll
import sys::poll::Completion
import sys::process
import sys::signal
import sys::time

// The keys of the ChildExited completions within `ns`, summed.
fn exits(@inout p: poll::Poller, want: usize, ns: u64) panic(NetError!) -> usize {
    var got:    [Completion] = []
    var keys:   usize        = 0
    var seen:   usize        = 0
    var waited: u64          = 0
    while waited < ns && seen < want {
        p.wait(&got, 50000000)
        waited += 50000000
        for const done in got {
            match done {
                case .ChildExited(const key) {
                    keys += key
                    seen += 1
                } default { }
            }
        }
    }

    return keys
}

fn start(me: OsStr, mode: string) panic(SpawnError!) -> process::Child {
    const a: [OsStr; 1] = [OsStr::of(mode)]
    return process::start(
        process::Command { program: me, args: a[0..1], env: null, cwd: null },
    )
}

// One thread's poller and child: what it saw, and when (monotonic ns).
struct Waiter {
    var pid:   u32   = 0
    var key:   usize = 0
    var began: u64   = 0
    var seen:  u64   = 0
    var keys:  usize = 0
}

fn wait_one(arg: unsafe *void) {
    const unsafe *w = unsafe (arg as unsafe *Waiter)
    try {
        var p   = poll::Poller::create()
        var src = poll::Source()
        unsafe p.watch_exit(
            &src,
            handle::RawHandle { value: unsafe w->pid as isize },
            unsafe w->key,
        )

        var   got:  [Completion] = []
        const began              = time::monotonic_ns()
        unsafe {
            w->began = began
        }

        // waits of ten seconds: each SIGCHLD (the other child's too) ends
        // one, and without a wake the first would last all ten
        while unsafe w->keys == 0 && time::monotonic_ns() - began < 10000000000 {
            p.wait(&got, 10000000000)
            for const done in got {
                match done {
                    case .ChildExited(const key) {
                        unsafe {
                            w->keys += key
                        }
                    } default { }
                }
            }
        }

        unsafe {
            w->seen = time::monotonic_ns()
        }

        unsafe p.detach(&src)
    } catch { }
}

// The children end 1 s after the start; each thread must be in its wait
// by then and report the end within 1 s of it.
fn two_pollers(me: OsStr) panic(SpawnError!) -> i32 {
    const t0 = time::monotonic_ns()
    var   a  = start(me, "late")
    var   b  = start(me, "late")
    var   wa = Waiter { pid: a.pid(), key: 21 }
    var   wb = Waiter { pid: b.pid(), key: 22 }
    var ta = unsafe osthread::create(
        wait_one,
        unsafe (&wa as unsafe *Waiter as unsafe *void),
        osthread::Options {},
    )

    var tb = unsafe osthread::create(
        wait_one,
        unsafe (&wb as unsafe *Waiter as unsafe *void),
        osthread::Options {},
    )

    osthread::join(ta)
    osthread::join(tb)
    a.wait()
    b.wait()
    if wa.keys != 21 || wb.keys != 22 {
        return 30
    }

    if wa.began - t0 > 900000000 || wb.began - t0 > 900000000 {
        return 31
    }

    if wa.seen - t0 > 2000000000 || wb.seen - t0 > 2000000000 {
        return 32
    }

    return 0
}

fn run() panic(NetError!) -> i32 {
    signal::test_allow_pidfd(false)
    const me = process::exe_path()
    var   p  = poll::Poller::create()
    if p.test_on_io_uring() {
        return 10
    }

    var c = start(me.as_os_str(), "exit")
    if c.handle().value != -1 {
        return 11
    }

    if c.exit_watch().value != c.pid() as isize {
        return 12
    }

    var src = poll::Source()
    unsafe p.watch_exit(&src, c.exit_watch(), 9)
    if exits(&p, 1, 10000000000) != 9 {
        return 13
    }

    // reported, not reaped
    match c.wait() {
        case .Exited(var code) {
            if code != 3 {
                return 14
            }
        } default {
            return 15
        }
    }

    unsafe p.detach(&src)

    // ended before the watch
    var early = start(me.as_os_str(), "exit")
    time::sleep_ns(200000000)

    var src2 = poll::Source()
    unsafe p.watch_exit(&src2, early.exit_watch(), 5)
    if exits(&p, 1, 10000000000) != 5 {
        return 16
    }

    early.wait()
    unsafe p.detach(&src2)

    // detached while it runs: nothing after
    var slow = start(me.as_os_str(), "sleep")
    var src3 = poll::Source()
    unsafe p.watch_exit(&src3, slow.exit_watch(), 7)
    unsafe p.detach(&src3)
    slow.kill()
    slow.wait()
    if exits(&p, 1, 200000000) != 0 {
        return 17
    }

    return two_pollers(me.as_os_str())
}

fn main() -> i32 {
    const mode: OsStr? = args::get(1)
    if mode != null {
        if mode.bytes()[0] == 0x73 { // "sleep"
            time::sleep_ns(60000000000)
        }

        if mode.bytes()[0] == 0x6C { // "late"
            time::sleep_ns(1000000000)
        }

        return 3
    }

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
// RUN: %kairo --sys-dir %t.sys -DKAIRO_SYS_TEST %s -o %t.exe
// RUN: %t.exe
