// rand::fill fills the whole buffer with bytes from the OS: 64 of them are never all
// zero, and two fills differ.

import sys::rand

fn main() -> i32 {
    var one: [u8; 64]
    var two: [u8; 64]
    var a: [u8;] = one[0..64]
    var b: [u8;] = two[0..64]
    for var i: usize = 0; i < 64; ++i {
        a[i] = 0
        b[i] = 0
    }
    rand::fill(&a)
    rand::fill(&b)
    var seen: u8 = 0
    var tail: u8 = 0
    var same = true
    for var i: usize = 0; i < 64; ++i {
        seen = seen | a[i]
        if i >= 48 { tail = tail | a[i] }
        if a[i] != b[i] { same = false }
    }
    if seen == 0 { return 1 }
    // the end of the buffer is filled too, not only its start
    if tail == 0 { return 2 }
    if same { return 3 }
    var none: [u8;] = one[0..0]
    rand::fill(&none)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: %t.exe
