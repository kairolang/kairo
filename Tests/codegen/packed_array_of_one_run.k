// An array of one record is packed inside a '@packed' record on every target,
// where the record alone keeps its alignment on some (SC518W names the array as
// the way out). A record of nine bytes is read from a buffer through such a
// struct: every value comes from its own bytes, also at an odd address, and a
// value written through the struct lands on them

import std::println

struct Inner { var a: u8; var b: u32 }
@packed struct Rec { var x: u8; var i: [Inner; 1]; var y: u16 }

fn main() -> i32 {
    // x, then 'a', three bytes of padding and 'b' of Inner, then y
    var raw: [u8; 23] = [
        0,
        7, 1, 0, 0, 0, 0x78, 0x56, 0x34, 0x12, 0xCD, 0xAB,
        9, 2, 0, 0, 0, 0x04, 0x03, 0x02, 0x01, 0x22, 0x11,
    ]

    var unsafe *recs = unsafe (&raw[1] as unsafe *Rec)
    println(f"size {sizeof Rec} align {alignof Rec}")
    for var k: usize = 0; k < 2; ++k {
        var r     = unsafe recs[k]
        var inner = r.i[0]
        println(f"{r.x} {inner.a} {inner.b:x} {r.y:x}")
    }

    var w     = unsafe recs[1]
    w.i[0].b  = 0xAABBCCDD
    unsafe { recs[1] = w }
    println(f"{raw[17]:x} {raw[18]:x} {raw[19]:x} {raw[20]:x} {raw[21]:x}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d/o0 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// QUIET-NOT: SC518
// OUT: size 11 align 1
// OUT-NEXT: 7 1 12345678 abcd
// OUT-NEXT: 9 2 1020304 1122
// OUT-NEXT: dd cc bb aa 22
