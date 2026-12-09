// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
//
// A lane vector is an ordinary value: a field, an
// array element, a `V?`, a generic argument, behind a pointer, bit-cast;
// its size is its width and its alignment the target ABI's.

import std::io

struct Pair {
    var a: __builtin_f32x4
    var n: i32
}

fn <T> id(x: T) -> T {
    return x
}

fn main() -> i32 {
    var v: __builtin_i32x4 = [10, 20, 30, 40]
    var o: __builtin_i32x4? = v
    var arr: [__builtin_i32x4; 2] = [v, v]
    var p = Pair{ a: [1.0, 2.0, 3.0, 4.0], n: 7 }
    var w = id(v)
    var *ptr = &v
    var cp: *const __builtin_i32x4 = ptr
    // CHECK: 40 30 2 10
    io::println(f"{w[3]} {arr[1][2]} {p.a[1]} {(*cp)[0]}")
    if o? {
        // CHECK: 10
        io::println(f"{o[0]}")
    }

    // CHECK: 32 64 16 16
    io::println(f"{__builtin_size_of<__builtin_f32x8>()} {__builtin_align_of<__builtin_f32x16>()} {__builtin_size_of<__builtin_m8x16>()} {__builtin_align_of<__builtin_m64x2>()}")
    var bits = __builtin_bitcast<__builtin_u32x4, __builtin_f32x4>(p.a)
    // CHECK: 1065353216
    io::println(f"{bits[0]}")
    var m = id(v == w)
    // CHECK: true
    io::println(f"{__builtin_simd_all(m)}")
    return 0
}

// REQUIRES: host-x86_64
