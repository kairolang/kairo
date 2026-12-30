// An update of an atomic float that is a load and a compare-exchange ends at
// compile time as in the running program: a NaN is the value that was read, and
// a zero keeps its sign.

import std::io::println

eval(maybe) fn doubled_f32(held: f32) -> i32 {
    var n: atomic f32 = held
    n *= 2.0
    var x = n.load()
    if x != x {
        return 1
    }

    return if (x == 0.0 && 1.0 / x < 0.0) => 2 else => x as i32
}

eval(maybe) fn doubled_f64(held: f64) -> i32 {
    var n: atomic f64 = held
    n *= 2.0
    var x = n.load()
    if x != x {
        return 1
    }

    return if (x == 0.0 && 1.0 / x < 0.0) => 2 else => x as i32
}

eval NAN_F32: f32 = 0.0 / 0.0
eval NAN_F64: f64 = 0.0 / 0.0

eval NAN_1  = doubled_f32(NAN_F32)
eval SIGN_1 = doubled_f32(-0.0)
eval FOUR_1 = doubled_f32(2.0)
eval NAN_2  = doubled_f64(NAN_F64)
eval SIGN_2 = doubled_f64(-0.0)
eval FOUR_2 = doubled_f64(2.0)

@no_inline
fn run(nan: f32, zero: f32, two: f32) {
    println(f"{doubled_f32(nan)} {doubled_f32(-zero)} {doubled_f32(two)}")
    println(
        f"{doubled_f64(nan as f64)} {doubled_f64(-zero as f64)} {doubled_f64(two as f64)}",
    )
}

fn main() -> i32 {
    println(f"{NAN_1} {SIGN_1} {FOUR_1}")
    println(f"{NAN_2} {SIGN_2} {FOUR_2}")
    run(NAN_F32, 0.0, 2.0)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      1 2 4
// CHECK-NEXT: 1 2 4
// CHECK-NEXT: 1 2 4
// CHECK-NEXT: 1 2 4
