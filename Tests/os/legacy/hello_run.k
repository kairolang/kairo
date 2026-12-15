// A boot sector written in Kairo prints through int 10h: the BIOS loads the
// 512 bytes at 0x7C00, the image's start code sets the segments and the
// stack and calls main, and each character goes out through the teletype
// call. Returning from main halts the machine.

import os::legacy::int10

static msg: [u8; 14] = [
    'k' as u8, 'a' as u8, 'i' as u8, 'r' as u8, 'o' as u8, ' ' as u8,
    'b' as u8, 'o' as u8, 'o' as u8, 't' as u8, ' ' as u8, 'o' as u8, 'k' as u8,
    0x0A,
]

fn main() -> i32 {
    for var i: usize = 0; i < 14; ++i {
        unsafe int10::teletype(msg[i])
    }

    return 0
}

// CHECK: kairo boot ok

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.img
// RUN: %kairo %s --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.img
// RUN: %qemu_boot %t.disk %t.img --until "boot ok" | %FileCheck %s
