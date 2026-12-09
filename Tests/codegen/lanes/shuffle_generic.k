// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
//
// Shuffles whose result and operands are type parameters,
// each at two instances: one source reversed, a narrowing with R apart
// from V, a mask; a value parameter as an index beside literals of other
// integer types, and a concrete index list mixing integer types: each
// index is an integer of any type.

import std::io

eval U1: u64 = 1
eval I8: i8 = 2

fn <V> rev(a: V) -> V {
    return __builtin_simd_shuffle<V>(a, a, [3, 2, 1, 0])
}

fn <R, V> low(a: V) -> R {
    return __builtin_simd_shuffle<R>(a, a, [0, 1, 2, 3])
}

fn <V, eval J: u64> pick(a: V, b: V) -> V {
    return __builtin_simd_shuffle<V>(a, b, [J, 5 as u8, 2, 3 as i64])
}

fn main() -> i32 {
    var f: __builtin_f32x4 = [1.0, 2.0, 3.0, 4.0]
    var i: __builtin_i32x4 = [10, 20, 30, 40]
    var j: __builtin_i32x4 = [50, 60, 70, 80]
    var g: __builtin_f32x8 = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0]
    var h: __builtin_i64x4 = [5, 6, 7, 8]
    var t: __builtin_f32x4 = [2.5, 2.5, 2.5, 2.5]
    var a = rev(f)
    var b = rev(i)
    var c = low<__builtin_f32x4, __builtin_f32x8>(g)
    var d = low<__builtin_i64x4, __builtin_i64x4>(h)
    var e = pick<__builtin_i32x4, 7>(i, j)
    var k = pick<__builtin_f32x4, 4>(f, f)
    var l = __builtin_simd_shuffle<__builtin_i32x4>(i, j, [U1, I8, 0 as u32, 7 as i16])
    var m = rev(f > t)
    io::println(f"rev f32 {a[0]} {a[1]} {a[2]} {a[3]}")
    io::println(f"rev i32 {b[0]} {b[1]} {b[2]} {b[3]}")
    io::println(f"low f32x8 {c[0]} {c[1]} {c[2]} {c[3]}")
    io::println(f"low i64x4 {d[0]} {d[1]} {d[2]} {d[3]}")
    io::println(f"pick i32 {e[0]} {e[1]} {e[2]} {e[3]}")
    io::println(f"pick f32 {k[0]} {k[1]} {k[2]} {k[3]}")
    io::println(f"mixed {l[0]} {l[1]} {l[2]} {l[3]}")
    io::println(f"rev mask {__builtin_simd_bitmask(m)}")
    return 0
}

// --- lit wiring ---
// CHECK: rev f32 4 3 2 1
// CHECK: rev i32 40 30 20 10
// CHECK: low f32x8 1 2 3 4
// CHECK: low i64x4 5 6 7 8
// CHECK: pick i32 80 60 30 40
// CHECK: pick f32 1 2 3 4
// CHECK: mixed 20 30 10 80
// CHECK: rev mask 3
