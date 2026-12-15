// sys::time's sleep on a legacy BIOS, on QEMU's default processor, which
// reports no counter rate through CPUID: the clock times the counter
// against the PIT. In 16-bit code there is no scheduler and the os layer's
// runtime measures the rate alone; under Multiboot the scheduler's chain
// does. Ten sleeps of 200 ms start on an edge of the CMOS clock's seconds
// (QEMU's -rtc, the host's time): two whole seconds have passed after them
// and three have not, so each sleep is 200 ms to 300 ms on average.

import os::arch::x86
import sys::handle
import sys::time
import sys::tty

fn line(text: [const u8;]) {
    try {
        tty::write_text(handle::stdout(), text)
    } catch {
    }
}

// The CMOS clock's seconds, in binary, read outside an update.
fn rtc_seconds() -> u32 {
    loop {
        x86::port_out8(0x70, 0x0A)
        if (x86::port_in8(0x71) & 0x80) == 0 {
            break
        }
    }

    x86::port_out8(0x70, 0x0B)
    const binary = (x86::port_in8(0x71) & 0x04) != 0
    x86::port_out8(0x70, 0x00)
    const s = x86::port_in8(0x71) as u32
    return if binary => s else => (s >> 4) * 10 + (s & 15)
}

fn main() -> i32 {
    line(b"legacy time:\n")
    const s0 = rtc_seconds()
    var s1 = s0
    while s1 == s0 {
        s1 = rtc_seconds()
    }

    for var i: i32 = 0; i < 10; ++i {
        time::sleep_ns(200000000)
    }

    const n = (rtc_seconds() + 60 - s1) % 60
    line(if n == 2 => b"2 s after ten sleeps of 200 ms\n" else if n < 2 => b"sleeps too short\n" else => b"sleeps too long\n")
    line(b"legacy done\n")
    return 0
}

// CHECK: legacy time:
// CHECK-NEXT: 2 s after ten sleeps of 200 ms
// CHECK-NEXT: legacy done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.s1 %t.s2 %t.elf
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo %S/inputs/stage1.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo --sys-dir %t.sys %s --target=i686-unknown-none-code16 -Oz --image=flat -o %t.s2
// RUN: %qemu_boot %t.disk %t.s1 %t.s2@1 --until "legacy done" | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %s --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.elf --until "legacy done" | %FileCheck %s
