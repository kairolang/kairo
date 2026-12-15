// The int 15h E820 address map, walked from a second stage and printed as
// base, length and type. QEMU's default machine has 128 MiB: conventional
// memory up to the EBDA, then usable memory from 1 MiB. The run ends by
// waiting three timer ticks (int 1Ah), so the BIOS has copied the screen
// out, and powering off through APM.

import os::legacy::int10
import os::legacy::int15
import os::legacy::int1a

fn hex(v: u32) {
    for var i: u32 = 0; i < 8; ++i {
        var d = (v >> (28 - 4 * i)) & 0xF
        var ch = if (d < 10) => (d + 0x30) else => d + 0x37
        unsafe int10::teletype(ch as u8)
    }
}

fn main() -> i32 {
    var e: int15::E820Entry
    var next: u32 = 0
    while true {
        if unsafe int15::e820(unsafe &e, unsafe &next) == 0 {
            break
        }

        hex((e.base >> 32) as u32)
        hex(e.base as u32)
        unsafe int10::teletype(' ' as u8)
        hex((e.length >> 32) as u32)
        hex(e.length as u32)
        unsafe int10::teletype(' ' as u8)
        hex(e.kind)
        unsafe int10::teletype(0x0D)
        unsafe int10::teletype(0x0A)
        if next == 0 {
            break
        }
    }

    var t = unsafe int1a::ticks()
    while unsafe int1a::ticks() - t < 3 {}
    unsafe int15::apm_power_off()
    return 0
}

// CHECK: 0000000000000000 000000000009FC00 00000001
// CHECK: 0000000000100000 0000000007EE0000 00000001
// CHECK: 00000000FFFC0000 0000000000040000 00000002

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.s1 %t.s2
// RUN: %kairo %S/inputs/stage1.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo %s --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=flat -o %t.s2
// RUN: %qemu_boot %t.disk %t.s1 %t.s2@1 | %FileCheck %s
