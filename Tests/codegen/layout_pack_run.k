// `@pack(N)` caps each member's alignment at N, as `#pragma pack(N)` does;
// `@pack(1)` is `@packed`. Each line prints the size and alignment the
// program has, the offset Kairo folds (`offsetof`) beside the one measured
// from the field's address, and whether the `eval if` below, which folds
// Kairo's own layout, agreed.

import std::io::println

@pack(1) struct Q1 { var a: u8; var b: u32; var c: u16 }
@packed struct QP { var a: u8; var b: u32; var c: u16 }
@pack(2) struct P2 { var a: u8; var b: u32; var c: u8; var d: u64 }
@pack(4) struct P4 { var a: u8; var b: u64; var c: u16; var d: u32 }
@pack(8) struct P8 { var a: u8; var b: u32 }
@pack(1) @align(8) struct A1 { var a: u8; var b: u32 }
@packed @align(8) struct AP { var a: u8; var b: u32 }
@pack(2) union PU { var a: u8; var b: u64 }
struct Outer { var a: u8; var p: P2 }
// a zero-sized field aligned to 8 in an @pack(2) record: the cap holds it at 2
struct Z8 { var x: [u64; 0] }
@pack(2) struct PZ { var a: u8; var z: Z8; var b: u32; var c: u8 }

// An ADT over a packed record: its size is Kairo's, pinned by a static_assert.
enum <T> Opt { Some { v: T }, None }

eval if (sizeof Q1 == 7) && (alignof Q1 == 1) && (offsetof Q1.c == 5) { fn q1_fold() -> bool { return true } } else { fn q1_fold() -> bool { return false } }
eval if (sizeof QP == 7) && (alignof QP == 1) && (offsetof QP.c == 5) { fn qp_fold() -> bool { return true } } else { fn qp_fold() -> bool { return false } }
eval if (sizeof P2 == 16) && (alignof P2 == 2) && (offsetof P2.d == 8) { fn p2_fold() -> bool { return true } } else { fn p2_fold() -> bool { return false } }
eval if (sizeof P4 == 20) && (alignof P4 == 4) && (offsetof P4.d == 16) { fn p4_fold() -> bool { return true } } else { fn p4_fold() -> bool { return false } }
eval if (sizeof P8 == 8) && (alignof P8 == 4) { fn p8_fold() -> bool { return true } } else { fn p8_fold() -> bool { return false } }
eval if (sizeof Outer == 18) && (alignof Outer == 2) && (offsetof Outer.p == 2) { fn outer_fold() -> bool { return true } } else { fn outer_fold() -> bool { return false } }

fn at(base: unsafe *u8, p: unsafe *u8) -> usize { return (p as usize) - (base as usize) }

fn main() -> i32 {
    var q1 = Q1()
    var unsafe *b1 = unsafe (unsafe &q1 as unsafe *u8)
    println(f"Q1 {sizeof Q1} {alignof Q1} b={offsetof Q1.b}/{at(b1, unsafe (unsafe &q1.b as unsafe *u8))} c={offsetof Q1.c}/{at(b1, unsafe (unsafe &q1.c as unsafe *u8))} {q1_fold()}")

    var qp = QP()
    var unsafe *bp = unsafe (unsafe &qp as unsafe *u8)
    println(f"QP {sizeof QP} {alignof QP} b={offsetof QP.b}/{at(bp, unsafe (unsafe &qp.b as unsafe *u8))} c={offsetof QP.c}/{at(bp, unsafe (unsafe &qp.c as unsafe *u8))} {qp_fold()}")

    var p2 = P2()
    var unsafe *b2 = unsafe (unsafe &p2 as unsafe *u8)
    println(f"P2 {sizeof P2} {alignof P2} b={offsetof P2.b}/{at(b2, unsafe (unsafe &p2.b as unsafe *u8))} c={offsetof P2.c}/{at(b2, unsafe &p2.c)} d={offsetof P2.d}/{at(b2, unsafe (unsafe &p2.d as unsafe *u8))} {p2_fold()}")

    var p4 = P4()
    var unsafe *b4 = unsafe (unsafe &p4 as unsafe *u8)
    println(f"P4 {sizeof P4} {alignof P4} b={offsetof P4.b}/{at(b4, unsafe (unsafe &p4.b as unsafe *u8))} c={offsetof P4.c}/{at(b4, unsafe (unsafe &p4.c as unsafe *u8))} d={offsetof P4.d}/{at(b4, unsafe (unsafe &p4.d as unsafe *u8))} {p4_fold()}")

    var p8 = P8()
    var unsafe *b8 = unsafe (unsafe &p8 as unsafe *u8)
    println(f"P8 {sizeof P8} {alignof P8} b={offsetof P8.b}/{at(b8, unsafe (unsafe &p8.b as unsafe *u8))} {p8_fold()}")

    println(f"PU {sizeof PU} {alignof PU}")

    var o = Outer()
    var unsafe *bo = unsafe (unsafe &o as unsafe *u8)
    println(f"Outer {sizeof Outer} {alignof Outer} p={offsetof Outer.p}/{at(bo, unsafe (unsafe &o.p as unsafe *u8))} {outer_fold()}")

    var o2: Opt<P2> = Opt<P2>::None
    var o4: Opt<P4> = Opt<P4>::None
    println(f"Opt {sizeof Opt<P2>} {sizeof Opt<P4>}")

    p2.d = 0x1122334455667788
    p2.b = 7
    p2.b += 5
    println(f"values {p2.b} {p2.d}")
    var pz = PZ()
    var unsafe *bz = unsafe (unsafe &pz as unsafe *u8)
    println(f"PZ {sizeof PZ} {alignof PZ} b={offsetof PZ.b}/{at(bz, unsafe (unsafe &pz.b as unsafe *u8))} c={offsetof PZ.c}/{at(bz, unsafe &pz.c)}")
    println(f"A1 {sizeof A1} {alignof A1} b={offsetof A1.b} AP {sizeof AP} {alignof AP} b={offsetof AP.b}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: Q1 7 1 b=1/1 c=5/5 true
// CHECK-NEXT: QP 7 1 b=1/1 c=5/5 true
// CHECK-NEXT: P2 16 2 b=2/2 c=6/6 d=8/8 true
// CHECK-NEXT: P4 20 4 b=4/4 c=12/12 d=16/16 true
// CHECK-NEXT: P8 8 4 b=4/4 true
// CHECK-NEXT: PU 8 2
// CHECK-NEXT: Outer 18 2 p=2/2 true
// CHECK-NEXT: Opt 18 24
// CHECK-NEXT: values 12 1234605616436508552
// CHECK-NEXT: PZ 8 2 b=2/2 c=6/6
// CHECK-NEXT: A1 8 8 b=1 AP 8 8 b=1

// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX-DAG: struct __attribute{{(__)?}}((packed)) Q1
// CXX-DAG: __attribute{{(__)?}}((packed, aligned(2))) {{.*}} b;
