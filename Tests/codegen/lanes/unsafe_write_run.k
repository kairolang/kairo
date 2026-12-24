// A write to a lane written with an `unsafe` prefix is the write to the lane:
// the prefix drops no check, so every form of the bare write compiles.

import std::io::println

type I4 = __builtin_i32x4
type M4 = __builtin_m32x4

var calls: i32 = 0

fn val(x: i32) -> i32 {
    calls += 1
    return x
}

fn main() -> i32 {
    var v: I4    = [1, 2, 3, 4]
    var i: usize = 1
    unsafe v[i] = 9
    unsafe v[i] += 1
    unsafe v[i]++
    ++unsafe v[i]
    unsafe v[i] |= 1
    println(f"constant {v[1]}")

    unsafe v[i] += val(2)
    var a = (unsafe v[i] ^= val(1))
    println(f"ordered {v[1]} {a}")

    var m: M4 = [true, true, false, false]
    unsafe m[i] = false
    println(f"mask {m[1]}")

    var xs: [I4] = [[1, 2, 3, 4]]
    unsafe xs[0][1] = val(7)
    unsafe xs[0][1] += val(1)
    println(f"element {xs[0][1]} calls {calls}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.O0.exe %t.O2.exe
// RUN: %kairo %s -O0 -o %t.O0.exe
// RUN: %t.O0.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.O2.exe
// RUN: %t.O2.exe | %FileCheck %s
// CHECK: constant 13
// CHECK-NEXT: ordered 14 14
// CHECK-NEXT: mask false
// CHECK-NEXT: element 8 calls 4
