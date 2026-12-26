// The value of every operator on an atomic is the one it has on a plain
// variable: the value stored by `=`, the new value of an update, the old one
// of a postfix step; and the arithmetic is the plain T's, wrap included.

import std::io::println

enum Level {
    Low,
    High,
}

enum Bad {
    Stop,
}

@no_inline
fn give(v: i64) panic(Bad) -> i64 {
    if v < 0 {
        panic Bad::Stop
    }

    return v
}

// A right side that leaves runs before the place is touched.
fn leaves(n: *atomic i64) -> i64 {
    for i in 0..3 {
        *n += try give(1 - i as i64) catch => break
    }

    *n *= try give(-1) catch => return *n

    return -1
}

fn main() -> i32 {
    var n: atomic i64 = 10
    var a             = (n = 9)
    var b             = (n += 1)
    var c             = (n -= 4)
    println(f"{a} {b} {c} {++n} {n++} {--n} {n--} {n}")

    n = 13
    println(f"{n *= 3} {n /= 2} {n %= 11} {n <<= 4} {n >>= 1} {n}")
    println(f"{n &= 60} {n |= 3} {n ^= 1} {n}")

    var u: atomic u8 = 255
    println(f"{u += 1} {u -= 1} {u++} {u}")

    var on: atomic bool = false
    println(f"{on |= true} {on ^= true} {on &= true} {on}")

    var f: atomic f64 = 1.5
    println(f"{f += 1.0} {f *= 2.0} {f /= 4.0} {f -= 0.5}")

    var c8: atomic char  = 'a'
    var lv: atomic Level = Level::Low
    lv = Level::High
    println(f"{c8} {lv == Level::High} {-n} {~n} {!on}")

    n = 0
    println(f"{leaves(&n)} {n}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 9 10 6 7 7 7 7 6
// CHECK-NEXT: 39 19 8 128 64 64
// CHECK-NEXT: 0 3 2 2
// CHECK-NEXT: 0 255 255 0
// CHECK-NEXT: true false false false
// CHECK-NEXT: 2.5 5 1.25 0.75
// CHECK-NEXT: a true -2 -3 true
// CHECK-NEXT: 1 1
//
// RUN: rm -rf %t.ir
// RUN: %kairo %s --emit=llvm-ir -O1 --cache-dir %t.ir
// RUN: %FileCheck %s --check-prefix=IR < %t.ir/operator_values.ll
// IR: cmpxchg weak {{.*}} seq_cst seq_cst
