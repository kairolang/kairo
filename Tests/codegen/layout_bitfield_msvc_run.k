// `@fieldwidth(N)` and `@pack(N)` on the Microsoft C++ ABI, run under Wine.
// A bit-field shares the open storage unit only when its declared type has
// the unit's size and the unit has N bits left; otherwise it opens a unit of
// its type's size at its alignment, and the field after a bit-field starts
// after the whole unit. B3 shows the rule: its u8 and u16 bit-fields take
// two units here and one on Itanium (layout_bitfield_run.k has the same
// records). Each line prints the size and alignment the program has, the
// offset Kairo folds (`offsetof`) beside the one measured from the field's
// address, and whether the `eval if` below, which folds Kairo's own layout,
// agreed.

import std::io::println

enum Mode { Off, Low, High }

// 3 + 4 bits in one byte, c after them in the first u32 unit, d crossing
// into the next one.
struct B1 {
    @fieldwidth(3) var a: u8
    @fieldwidth(4) var b: u8
    @fieldwidth(20) var c: u32
    @fieldwidth(20) var d: u32
    var e: u8
}

// An ADT over a record with bit-fields: its size is Kairo's, pinned by a
// static_assert.
enum <T> Opt { Some { v: T }, None }

// A bool and a plain enum bit-field between plain fields.
struct B2 {
    var x: u8
    @fieldwidth(1) var on: bool = false
    @fieldwidth(2) var mode: Mode = Mode::Low
    @fieldwidth(9) var n: u16
    var y: u8
}

// Declared types of different sizes share one unit.
struct B3 {
    @fieldwidth(4) var a: u8
    @fieldwidth(4) var b: u16
    var c: u8
}

// Packed: no padding before a bit-field that crosses its unit.
@packed struct B4 {
    @fieldwidth(3) var a: u8
    @fieldwidth(30) var b: u32
    var c: u8
}

// `@pack(4)` caps the plain u64; the bit-fields' types are aligned to 4 or less.
@pack(4) struct B5 {
    @fieldwidth(5) var a: u16
    @fieldwidth(3) var b: u8
    var c: u64
}

eval if (sizeof B1 == 16) && (alignof B1 == 4) && (offsetof B1.e == 12) { fn b1_fold() -> bool { return true } } else { fn b1_fold() -> bool { return false } }
eval if (sizeof B2 == 6) && (alignof B2 == 2) && (offsetof B2.y == 4) { fn b2_fold() -> bool { return true } } else { fn b2_fold() -> bool { return false } }
eval if (sizeof B3 == 6) && (alignof B3 == 2) && (offsetof B3.c == 4) { fn b3_fold() -> bool { return true } } else { fn b3_fold() -> bool { return false } }
eval if (sizeof B4 == 6) && (alignof B4 == 1) && (offsetof B4.c == 5) { fn b4_fold() -> bool { return true } } else { fn b4_fold() -> bool { return false } }
eval if (sizeof B5 == 12) && (alignof B5 == 4) && (offsetof B5.c == 4) { fn b5_fold() -> bool { return true } } else { fn b5_fold() -> bool { return false } }
eval if (sizeof P2 == 16) && (alignof P2 == 2) && (offsetof P2.d == 8) { fn p2_fold() -> bool { return true } } else { fn p2_fold() -> bool { return false } }

@pack(2) struct P2 { var a: u8; var b: u32; var c: u8; var d: u64 }

fn at(base: unsafe *u8, p: unsafe *u8) -> usize { return (p as usize) - (base as usize) }

fn main() -> i32 {
    var s1 = B1()
    var unsafe *p1 = unsafe (unsafe &s1 as unsafe *u8)
    println(f"B1 {sizeof B1} {alignof B1} e={offsetof B1.e}/{at(p1, unsafe &s1.e)} {b1_fold()}")

    var s2 = B2()
    var unsafe *p2 = unsafe (unsafe &s2 as unsafe *u8)
    println(f"B2 {sizeof B2} {alignof B2} y={offsetof B2.y}/{at(p2, unsafe &s2.y)} {b2_fold()}")

    var s3 = B3()
    var unsafe *p3 = unsafe (unsafe &s3 as unsafe *u8)
    println(f"B3 {sizeof B3} {alignof B3} c={offsetof B3.c}/{at(p3, unsafe &s3.c)} {b3_fold()}")

    var s4 = B4()
    var unsafe *p4 = unsafe (unsafe &s4 as unsafe *u8)
    println(f"B4 {sizeof B4} {alignof B4} c={offsetof B4.c}/{at(p4, unsafe &s4.c)} {b4_fold()}")

    var s5 = B5()
    var unsafe *p5 = unsafe (unsafe &s5 as unsafe *u8)
    println(f"B5 {sizeof B5} {alignof B5} c={offsetof B5.c}/{at(p5, unsafe (unsafe &s5.c as unsafe *u8))} {b5_fold()}")

    var q = P2()
    var unsafe *pq = unsafe (unsafe &q as unsafe *u8)
    println(f"P2 {sizeof P2} {alignof P2} b={offsetof P2.b}/{at(pq, unsafe (unsafe &q.b as unsafe *u8))} d={offsetof P2.d}/{at(pq, unsafe (unsafe &q.d as unsafe *u8))} {p2_fold()}")

    var o1: Opt<B1> = Opt<B1>::None
    var o3: Opt<B3> = Opt<B3>::None
    println(f"Opt {sizeof Opt<B1>} {sizeof Opt<B3>}")

    s1.a = 5
    s1.b = 9
    s1.c = 0xABCDE
    s1.d = 1
    s1.d += 2
    s1.e = 200
    s1.a += 4
    println(f"B1 values {s1.a} {s1.b} {s1.c} {s1.d} {s1.e}")

    s2.x = 1
    s2.on = true
    s2.mode = Mode::High
    s2.n = 511
    s2.y = 2
    var hi = s2.mode == Mode::High
    println(f"B2 values {s2.x} {s2.on} {hi} {s2.n} {s2.y}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: wine, sysroot-x86_64-windows-msvc, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %s --target=x86_64-windows-msvc -o %t/layout.exe --cache-dir %t/c
// RUN: %wine %t/layout.exe | %FileCheck %s
// RUN: %kairo %s --target=x86_64-windows-gnu -o %t/mingw.exe --cache-dir %t/c
// RUN: %wine %t/mingw.exe | %FileCheck %s
// CHECK: B1 16 4 e=12/12 true
// CHECK-NEXT: B2 6 2 y=4/4 true
// CHECK-NEXT: B3 6 2 c=4/4 true
// CHECK-NEXT: B4 6 1 c=5/5 true
// CHECK-NEXT: B5 12 4 c=4/4 true
// CHECK-NEXT: P2 16 2 b=2/2 d=8/8 true
// CHECK-NEXT: Opt 20 8
// CHECK-NEXT: B1 values 1 9 703710 3 200
// CHECK-NEXT: B2 values 1 true true 511 2
