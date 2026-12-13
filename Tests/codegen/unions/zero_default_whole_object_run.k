// The default clears every byte of the union, not just its first field:
// the wide field reads 0 after a narrow first field and a dirtied stack,
// and so does a union that is a field of a struct, default-built, and one
// made with an empty `U {}`.

import std::io::println

union W {
    var small: u8
    var wide:  u64
}

union Bits {
    var i: i32
    var f: f32
}

struct Holder {
    var k: i32
    var w: W
    var b: Bits
}

@no_inline
fn dirty() -> u64 {
    var buf: [u64; 16]
    for var i: usize = 0; i < 16; ++i {
        buf[i] = 0xFFFFFFFFFFFFFFFF
    }

    return buf[3]
}

@no_inline
fn fresh() -> Holder {
    var h: Holder
    return h
}

fn main() -> i32 {
    var d = dirty()
    var h = fresh()
    println(f"holder {h.k} {h.w.wide} {h.b.i} {h.b.f}")

    var e = W {}
    println(f"empty {e.wide} {e.small}")

    var b: Bits
    println(f"bits {b.i} {b.f}")
    return (h.w.wide + e.wide + (d & 1)) as i32 - 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: { %t.exe; echo "exit $?"; } | %FileCheck %s --match-full-lines
// CHECK: holder 0 0 0 0
// CHECK-NEXT: empty 0 0
// CHECK-NEXT: bits 0 0
// CHECK-NEXT: exit 0
