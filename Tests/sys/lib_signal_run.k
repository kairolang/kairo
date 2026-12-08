// sys::signal's Watch on the host: a raised SIGUSR1 arrives through
// sys::poll as one byte, the Signal's value; a signal another Watch holds,
// or one named twice, is an IoError of kind InvalidInput, and a dropped
// Watch frees its signals; Watch::wait takes a signal with no poller;
// SIGINT sent to a child that watches it reaches the child as
// Signal::Interrupt instead of ending it.

eval if defined!(__linux__) {
    import os::linux::sys as linux_sys
    import os::posix::misc as posix_misc
}

import sys::args
import sys::error::*
import sys::handle
import sys::os_str::*
import sys::pipe
import sys::poll
import sys::poll::Completion
import sys::process
import sys::signal
import sys::signal::Signal

// The first signal seen the Watch's pipe gives through a poller, or -1 when
// none comes within ten seconds.
fn next_signal(const w: signal::Watch) panic(NetError!) -> i32 {
    var p   = poll::Poller::create()
    var src = poll::Source()
    unsafe p.attach(&src, w.read_end(), 4)
    var   rec           = poll::Op()
    var   buf:  [u8; 1]
    var   view: [u8;]   = buf[0..1]
    const at:   u64?    = null
    unsafe p.submit_read(&src, &rec, &view, at)
    var got:  [Completion] = []
    var seen: i32          = -1
    for var round: i32 = 0; round < 200 && seen < 0; ++round {
        p.wait(&got, 50000000)
        for const done in got {
            match done {
                case .Finished(const key, const token, const bytes) {
                    if key == 4 && bytes == 1 {
                        seen = buf[0]
                    }
                } default { }
            }
        }
    }

    if seen < 0 {
        unsafe p.cancel(&src, &rec)
        p.wait(&got, 50000000)
    }

    unsafe p.detach(&src)
    return seen
}

fn raised() panic(NetError!) -> i32 {
    try {
        var w = signal::Watch::create([Signal::User1, Signal::User2])
        signal::raise(Signal::User1)
        const b = next_signal(w)
        if b != Signal::User1 as u8 as i32 {
            return 10
        }

        if (b as u8) as Signal != Signal::User1 {
            return 11
        }

        // held by `w`
        try {
            var again = signal::Watch::create([Signal::User1])
            return 12
        } catch e: IoError {
            if e.kind != ErrorKind::InvalidInput {
                return 18
            }
        }
    } catch {
        return 13
    }

    // named twice
    try {
        var twice = signal::Watch::create([Signal::Hangup, Signal::Hangup])
        return 14
    } catch e: IoError {
        if e.kind != ErrorKind::InvalidInput {
            return 19
        }
    } catch {
        return 15
    }

    // `w` and the failed Watches are gone: User1 and Hangup are free
    try {
        var w = signal::Watch::create([Signal::User1, Signal::Hangup])
        signal::raise(Signal::User1)
        if next_signal(w) != Signal::User1 as u8 as i32 {
            return 16
        }

        // the blocking wait, with no poller
        signal::raise(Signal::Hangup)
        if w.wait() != Signal::Hangup {
            return 40
        }
    } catch {
        return 17
    }

    return 0
}

// The child: watch Interrupt, tell the parent through stdout, then exit 7
// once Interrupt arrives through poll.
fn child() -> i32 {
    try {
        var w = signal::Watch::create([Signal::Interrupt])
        handle::write(handle::stdout(), b"r")
        if next_signal(w) != Signal::Interrupt as u8 as i32 {
            return 3
        }

        return 7
    } catch {
        return 2
    }
}

fn interrupted() panic(SpawnError!) -> i32 {
    var   p                      = pipe::create(false)
    const me                     = process::exe_path()
    const child_args: [OsStr; 1] = [OsStr::of("child")]
    var c = process::start(
        process::Command {
            program: me.as_os_str(),
            args:    child_args[0..1],
            env:     null,
            cwd:     null,
            stdout:  process::Stdio::Given { handle: p.write.raw() },
        },
    )

    var buf:  [u8; 1]
    var view: [u8;]   = buf[0..1]
    try {
        if handle::read(p.read.raw(), &view) != 1 || buf[0] != 0x72 {
            return 20
        }
    } catch {
        return 21
    }

    unsafe linux_sys::kill(c.pid() as i32, posix_misc::SIGINT)
    match c.wait() {
        case .Exited(var code) {
            if code != 7 {
                return 22 + code * 100
            }
        } default {
            return 29
        }
    }

    return 0
}

fn main() -> i32 {
    const mode: OsStr? = args::get(1)
    if mode != null {
        return child()
    }

    try {
        const r = raised()
        if r != 0 {
            return r
        }

        return interrupted()
    } catch {
        return 99
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: %t.exe
