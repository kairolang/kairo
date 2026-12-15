// int 13h reads into a heap buffer above 64 KiB, in a flat image whose heap
// lies there: the calls name the buffer by segment and offset, which reach
// the whole first MiB, CHS (ES:BX) and extended (the packet's segment and
// offset) alike. Each reads the boot sector, LBA 0, and checks its 0xAA55.
// A buffer past 1 MiB is refused with STATUS_INVALID_COMMAND (1) before the
// BIOS sees it. QEMU runs on KVM where the host has it: only KVM enforces
// real mode's 64 KiB segment limits.

import os::legacy::int13

fn has_aa55(const big: [u8], at: usize) -> bool {
    return big[at + 510] == 0x55 && big[at + 511] == 0xAA
}

fn main() -> i32 {
    var d         = int13::DRIVE_HARD_DISK_0
    var big: [u8]
    for var i: i32 = 0; i < 0x14000; ++i {
        big.push(0)
    }

    // the first element at or above 64 KiB
    const      base = unsafe (unsafe &big[0] as usize)
    const      at   = if base < 0x10000 => 0x10000 - base else => 0
    var unsafe *to  = unsafe (unsafe &big[at] as unsafe *void)

    const chs    = unsafe int13::read_chs(d, 0, 0, 1, 1, to)
    const chs_ok = has_aa55(big, at)
    big[at + 510] = 0

    var   p      = unsafe int13::packet(0, 1, to)
    const ext    = unsafe int13::read_ext(d, unsafe &p)
    const ext_ok = has_aa55(big, at) && p.count == 1

    var unsafe *high    = unsafe (0x100000 as usize as unsafe *void)
    const      chs_high = unsafe int13::read_chs(d, 0, 0, 1, 1, high)
    var        q        = unsafe int13::packet(0, 1, high)
    const      ext_high = unsafe int13::read_ext(d, unsafe &q)

    crash!(f"above 64 KiB {base + at >= 0x10000}: chs {chs} {chs_ok}, ext {ext} {ext_ok}; past 1 MiB: chs {chs_high}, ext {ext_high}; int13 heap done")
}

// CHECK: above 64 KiB true: chs 0 true, ext 0 true; past 1 MiB: chs 1, ext 1; int13 heap done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.s1 %t.s2
// RUN: %kairo %S/inputs/stage1_big.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo %s --target=i686-unknown-none-code16 -Oz --image=flat -o %t.s2
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.s2@1 --until "heap done" | %FileCheck %s
