// sys::signal with no OS, run on UEFI (a Watch is the stand-in pipe that raise writes
// to): number is the Linux numbering; a raised signal that is watched comes out of
// the Watch's pipe, through sys::poll and through wait, and the program goes on; one
// that is ignored is dropped; a Watch takes a signal back from ignore and gives it
// back when it is dropped; Child and WindowChange with no Watch do nothing; a second
// Watch on a held signal, or a signal named twice, is InvalidInput; a raise from a
// second thread wakes a wait and a poller in the first.

import os::uefi::misc::EfiResetShutdown
import os::uefi::uefibasetype::{EFI_HANDLE, EFI_STATUS, EFI_SUCCESS}
import os::uefi::uefispec::EFI_SYSTEM_TABLE
import sys::error::*
import sys::handle
import sys::os_str::*
import sys::osthread
import sys::poll
import sys::poll::Completion
import sys::signal
import sys::signal::Signal

fn say(const s: string) {
    var line = s.copy()
    line.push_string("\n")
    try {
        handle::write(handle::stdout(), OsStr::of(line).bytes())
    } catch {
    }
}

// The first signal the Watch's pipe gives through a poller, or -1 when none
// comes within two seconds.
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
    for var round: i32 = 0; round < 40 && seen < 0; ++round {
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

fn name(n: i32) -> string {
    if n == Signal::Interrupt as u8 { return "Interrupt" }
    if n == Signal::User1 as u8     { return "User1" }
    if n == Signal::User2 as u8     { return "User2" }
    if n == Signal::Hangup as u8    { return "Hangup" }
    return f"other {n}"
}

fn numbers() {
    var line = "numbers:"
    const all: [Signal; 10] = [
        Signal::Interrupt,
        Signal::Quit,
        Signal::Terminate,
        Signal::Hangup,
        Signal::User1,
        Signal::User2,
        Signal::Child,
        Signal::Pipe,
        Signal::WindowChange,
        Signal::Alarm,
    ]
    for var i: usize = 0; i < 10; ++i {
        line.push_string(f" {signal::number(all[i]) ?? -1}")
    }

    say(line)
}

fn watched() panic(NetError!, SpawnError!) {
    var w = signal::Watch::create([Signal::Interrupt, Signal::User1])
    signal::raise(Signal::Interrupt)
    say(f"poll saw: {name(next_signal(w))}")
    signal::raise(Signal::User1)
    var buf: [u8; 1]
    var view: [u8;] = buf[0..1]
    say(f"read saw: {handle::read(w.read_end(), &view)} byte, {name(buf[0] as i32)}")
    signal::raise(Signal::Interrupt)
    signal::raise(Signal::Interrupt)
    say(f"two raises: {name(next_signal(w))} then {name(next_signal(w))} then {name(next_signal(w))}")
    signal::raise(Signal::User1)
    say(f"wait saw: {name(w.wait() as u8)}")

    try {
        var again = signal::Watch::create([Signal::User1])
        say("second watch: no error")
    } catch e: IoError {
        say(f"second watch: InvalidInput {e.kind == ErrorKind::InvalidInput}")
    }

    try {
        var twice = signal::Watch::create([Signal::Hangup, Signal::Hangup])
        say("named twice: no error")
    } catch e: IoError {
        say(f"named twice: InvalidInput {e.kind == ErrorKind::InvalidInput}")
    }
}

// The Watch above is gone: User1 and Hangup are free again.
fn dropped() panic(NetError!, SpawnError!) {
    var w = signal::Watch::create([Signal::User1, Signal::Hangup])
    signal::raise(Signal::Hangup)
    say(f"after the drop: {name(next_signal(w))}")
}

fn ignored() panic(NetError!, SpawnError!) {
    signal::ignore(Signal::User2)
    signal::raise(Signal::User2)
    say("ignored raise: the program went on")
    {
        var w = signal::Watch::create([Signal::User2])
        signal::raise(Signal::User2)
        say(f"a watch on an ignored signal: {name(next_signal(w))}")
    }

    // the Watch gave the ignore back
    signal::raise(Signal::User2)
    say("ignored again: the program went on")
    signal::reset(Signal::User2)
    var w = signal::Watch::create([Signal::User2])
    signal::raise(Signal::User2)
    say(f"after reset: {name(next_signal(w))}")
}

fn by_default() panic(SpawnError!) {
    signal::raise(Signal::Child)
    signal::raise(Signal::WindowChange)
    say("child and window change: the program went on")
}

static box: unsafe *signal::Watch = &null

fn raiser(arg: unsafe *void) {
    osthread::yield_now()
    osthread::yield_now()
    try {
        signal::raise(Signal::User2)
    } catch {
    }
}

fn threads() panic(NetError!, SpawnError!) {
    var w = signal::Watch::create([Signal::User2])
    var t = unsafe osthread::create(raiser, &null, osthread::Options {})
    say(f"wait woken by a thread: {name(w.wait() as u8)}")
    osthread::join(t)
    var t2 = unsafe osthread::create(raiser, &null, osthread::Options {})
    say(f"poll woken by a thread: {name(next_signal(w))}")
    osthread::join(t2)
}

fn check() {
    try {
        numbers()
        watched()
        dropped()
        ignored()
        by_default()
        threads()
    } catch {
        say("failed")
    }
}

ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
    check()
    say("signal done")
    unsafe {
        st->RuntimeServices->ResetSystem(EfiResetShutdown, EFI_SUCCESS, 0, &null)
    }
    return EFI_SUCCESS
}

// CHECK:      numbers: 2 3 15 1 10 12 17 13 28 14
// CHECK-NEXT: poll saw: Interrupt
// CHECK-NEXT: read saw: 1 byte, User1
// CHECK-NEXT: two raises: Interrupt then Interrupt then other -1
// CHECK-NEXT: wait saw: User1
// CHECK-NEXT: second watch: InvalidInput true
// CHECK-NEXT: named twice: InvalidInput true
// CHECK-NEXT: after the drop: Hangup
// CHECK-NEXT: ignored raise: the program went on
// CHECK-NEXT: a watch on an ignored signal: User2
// CHECK-NEXT: ignored again: the program went on
// CHECK-NEXT: after reset: User2
// CHECK-NEXT: child and window change: the program went on
// CHECK-NEXT: wait woken by a thread: User2
// CHECK-NEXT: poll woken by a thread: User2
// CHECK-NEXT: signal done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "signal done" | %FileCheck %s %}
