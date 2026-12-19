// The BIOS from 32-bit protected mode: a Multiboot kernel (QEMU's -kernel, so
// SeaBIOS booted the machine) calls int 15h E820, int 10h teletype, int 1Ah
// and APM through os::legacy, which leaves protected mode for each call
// (the real-mode thunk) and comes back. bda::present says the BIOS is
// there; the map is QEMU's default 128 MiB, as e820_run.k sees it from
// 16-bit code. The run waits three timer ticks so the BIOS has copied the
// screen out, then powers off through APM.

import os::legacy::bda
import os::legacy::int10
import os::legacy::int15
import os::legacy::int1a

fn say(text: [const u8;]) {
    for c in text {
        unsafe int10::teletype(c)
    }
}

fn hex(v: u32) {
    for var i: u32 = 0; i < 8; ++i {
        var d  = (v >> (28 - 4 * i)) & 0xF
        var ch = if (d < 10) => (d + 0x30) else => d + 0x37
        unsafe int10::teletype(ch as u8)
    }
}

fn main() -> i32 {
    if !unsafe bda::present() {
        return 1
    }

    say(b"bios present\r\n")
    var e:    int15::E820Entry
    var next: u32              = 0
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
        say(b"\r\n")
        if next == 0 {
            break
        }
    }

    say(b"e820 32 done\r\n")
    var t = unsafe int1a::ticks()
    while unsafe int1a::ticks() - t < 3 { }
    unsafe int15::apm_power_off()
    return 0
}

// CHECK: bios present
// CHECK: 0000000000000000 000000000009FC00 00000001
// CHECK: 0000000000100000 0000000007EE0000 00000001
// CHECK: 00000000FFFC0000 0000000000040000 00000002
// CHECK: e820 32 done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.elf
// RUN: %kairo %s --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: python3 %S/inputs/qemu_kernel.py %t.elf --until "e820 32 done" | %FileCheck %s
