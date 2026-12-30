// sys on riscv64 UEFI: the modules a program uses most (fs from the boot
// volume, tty on the console, time, rand) build for the target and run under
// QEMU. The firmware's RNG protocol is rand's source here: Zkr's seed CSR
// is not readable from S-mode without the firmware's delegation, so a
// virtio-rng device stands in for the platform's.

import os::uefi::misc::EfiResetShutdown
import os::uefi::uefibasetype::{EFI_HANDLE, EFI_STATUS, EFI_SUCCESS}
import os::uefi::uefispec::EFI_SYSTEM_TABLE
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::rand
import sys::standin::clock
import sys::time
import sys::tty

fn say(const s: string) {
    var line = s.copy()
    line.push_string("\n")
    try {
        tty::write_text(handle::stdout(), OsStr::of(line).bytes())
    } catch {
    }
}

fn check() panic(FsError!) {
    // riscv64's time CSR has no register that gives its rate: the target's
    // code says it. QEMU's virt machine runs it at 10 MHz.
    clock::set_counter_hz(10000000)
    var f = fs::open(OsStr::of("/in.txt"), fs::OpenOptions { read: true })
    var buf: [u8; 64]
    var view: [u8;] = buf[0..64]
    const n = handle::read(f.raw(), &view)
    say(f"fs: {string::from_utf8(view[0..n]) ?? "<not utf-8>"}")
    handle::close(f)
    say(f"tty: out is a terminal {tty::is_terminal(handle::stdout())}")
    const t0 = time::monotonic_ns()
    time::sleep_ns(2000000)
    say(f"time: slept {time::monotonic_ns() - t0 >= 2000000}")
    var one: [u8; 16]
    var two: [u8; 16]
    var a: [u8;] = one[0..16]
    var b: [u8;] = two[0..16]
    rand::try_fill(&a)
    rand::try_fill(&b)
    var same = true
    for var i: usize = 0; i < 16; ++i {
        if a[i] != b[i] { same = false }
    }
    say(f"rand: two fills differ {!same}")
}

ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
    try {
        check()
        say("sys done")
    } catch {
        say("failed")
    }
    unsafe {
        st->RuntimeServices->ResetSystem(EfiResetShutdown, EFI_SUCCESS, 0, &null)
    }
    return EFI_SUCCESS
}

// CHECK: fs: hello from the volume
// CHECK: tty: out is a terminal true
// CHECK-NEXT: time: slept true
// CHECK-NEXT: rand: two fills differ true
// CHECK-NEXT: sys done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-riscv64-uefi
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=riscv64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-riscv64 %{ %uefi_run riscv64 %t.efi --files %S/inputs "--qemu=-device virtio-rng-pci" | %FileCheck %s %}
