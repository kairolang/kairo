// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
//
// A lane write whose right side is a call, on a lane vector local whose
// address is taken: the vector is bound, the lane is never a reference.

import std::io

type F4 = __builtin_f32x4
type I4 = __builtin_i32x4

fn f(x: f32) -> f32 {
    return x
}

fn h(x: i32) -> i32 {
    return x
}

fn sum(p: unsafe *F4) -> f32 {
    var s: f32 = 0.0
    for var i = 0; i < 4; ++i {
        s += unsafe (*p)[i]
    }
    return s
}

fn touch(p: unsafe *I4) {}

fn main() -> i32 {
    var x = __builtin_simd_splat<F4>(f(1.0))
    x[1] = f(2.0)
    x[3] += f(4.0)
    // CHECK: 1 2 1 5 9
    io::println(f"{x[0]} {x[1]} {x[2]} {x[3]} {sum(unsafe &x)}")

    var y = __builtin_simd_splat<I4>(h(7))
    y[2] = h(9)
    y[0] += h(1)
    touch(unsafe &y)
    // CHECK: 8 7 9 7
    io::println(f"{y[0]} {y[1]} {y[2]} {y[3]}")
    return 0
}
