// sys::signal with no OS, run on QEMU's virt board (aarch64 and riscv64, no firmware and no
// console to print to): number is the Linux numbering; a raised signal that is watched comes out
// of the Watch's pipe (read and wait) and the program goes on; one that is ignored is dropped; a
// signal that nothing watches or ignores takes POSIX's default, so Child does nothing and
// Terminate ends the program through the signal crash path. The one line the runtime writes at the
// end is the whole output: a failed check stops with its own message first.

import sys::error::*
import sys::handle
import sys::signal
import sys::signal::Signal

fn expect(ok: bool, msg: string) {
    if !ok {
        crash!(msg)
    }
}

fn read_one(const w: signal::Watch) panic(FsError!) -> i32 {
    var b: [u8; 1]
    var view: [u8;] = b[0..1]
    // an empty pipe raises would-block at once, since nothing here waits
    try {
        if handle::read(w.read_end(), &view) != 1 {
            return -1
        }
    } catch e: IoError {
        return -1
    }

    return b[0]
}

fn check() panic(FsError!, SpawnError!) {
    expect(signal::number(Signal::Interrupt) == 2, "signal: number of Interrupt")
    expect(signal::number(Signal::Alarm) == 14, "signal: number of Alarm")
    {
        var w = signal::Watch::create([Signal::Interrupt, Signal::User1])
        signal::raise(Signal::Interrupt)
        expect(read_one(w) == Signal::Interrupt as u8, "signal: a watched raise did not come out")
        signal::raise(Signal::User1)
        expect(w.wait() == Signal::User1, "signal: wait did not see the raise")
        try {
            var again = signal::Watch::create([Signal::User1])
            crash!("signal: a second Watch on a held signal")
        } catch e: IoError {
            expect(e.kind == ErrorKind::InvalidInput, "signal: the second Watch is not InvalidInput")
        }
    }

    // the Watch is gone: User1 is free, and ignore drops what is raised
    signal::ignore(Signal::User1)
    signal::raise(Signal::User1)
    {
        var w = signal::Watch::create([Signal::User1])
        expect(read_one(w) == -1, "signal: an ignored raise reached a later Watch")
        signal::raise(Signal::User1)
        expect(read_one(w) == Signal::User1 as u8, "signal: a Watch did not take the signal back from ignore")
    }

    signal::raise(Signal::User1)
    signal::raise(Signal::Child)
    signal::raise(Signal::WindowChange)
}

fn main() -> i32 {
    try {
        check()
        signal::raise(Signal::Terminate)
    } catch {
        crash!("signal: a call failed")
    }

    crash!("signal: the default action returned")
}

// CHECK:     kairo: terminated (SIGTERM)
// CHECK-NOT: signal:

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-aarch64, qemu-system-riscv64
// RUN: rm -rf %t.sys %t.a64 %t.rv64
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=aarch64-unknown-none-elf --image=virt -o %t.a64
// RUN: python3 %S/../../os/virt/inputs/qemu_virt.py aarch64 %t.a64 | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %s --target=riscv64-unknown-none-elf --image=virt -o %t.rv64
// RUN: python3 %S/../../os/virt/inputs/qemu_virt.py riscv64 %t.rv64 | %FileCheck %s
