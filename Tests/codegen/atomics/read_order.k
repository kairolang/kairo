// A read of an atomic takes its place in the order operands run in, and every
// kind of use reads the value: a condition, an index, a range, a slot of a
// literal, a compare, a cast, an f-string.

import std::io::println

struct Two {
    var a: i64
    var b: i64
}

struct Cell {
    var n: atomic i64 = 4
    var k: i64        = 1
}

fn bump(n: *atomic i64) -> i64 {
    *n += 100
    return 1
}

fn two(a: i64, b: i64) -> i64 {
    return a * 1000 + b
}

fn make() -> Cell {
    return Cell()
}

@no_inline
fn at(k: usize) -> usize {
    println(f"at {k}")
    return k
}

@no_inline
fn val(v: i64) -> i64 {
    println(f"val {v}")
    return v
}

fn main() -> i32 {
    var n: atomic i64 = 1
    println(f"{two(n, bump(&n))} {n}")

    n = 1
    var t = Two { a: n, b: bump(&n) }
    println(f"{t.a} {t.b} {n * 10 + bump(&n)}")

    // The right side first, then one operation.
    n = 1
    n += bump(&n)
    println(f"{n}")

    var a: [atomic i64; 3] = [0, 0, 0]
    var x                  = (a[at(1)] = val(5))
    println(f"{x} {a[1]}")

    var i: atomic usize = 1
    var l               = [10, 20, 30]
    if i == 1 && l[i] == 20 {
        println(f"{l[i]} {i as f64 + 0.5} {make().n}")
    }

    var sum = 0
    for k in 0..i {
        sum += k as i32 + 1
    }

    while i < 3 {
        i++
    }

    var pair = (i, n)
    println(f"{sum} {i} {pair.0} {[i, i].size()}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 1001 101
// CHECK-NEXT: 1 1 1011
// CHECK-NEXT: 102
// CHECK-NEXT: at 1
// CHECK-NEXT: val 5
// CHECK-NEXT: 5 5
// CHECK-NEXT: 20 1.5 4
// CHECK-NEXT: 1 3 3 2
//
// RUN: %kairo %s --print-ir-no-deps | %FileCheck %s --check-prefix=CXX
// CXX: __kairo_atomic_load
