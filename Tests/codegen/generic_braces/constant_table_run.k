// A list of constants in braces of a generic body for a specialization that stores
// its fields in another order, so that its class takes them one by one: each
// constant is worked out in the type the field has there. A row is the values from
// the braces on the concrete type, then from the generic body, for the first
// declaration and for the specialization.

import std::io::println

struct <T> Frac { var v: T; var k: [f32; 8] }
struct <T> Frac<*T> { var k: [f64; 8]; var v: *T }
struct FracOne { var k: [f32; 8] }
struct FracTwo { var k: [f64; 8] }

fn <T> frac(t: T) -> Frac<T> {
    return Frac<T> {
        v: t,
        k: [0.1 * 3, 0.3 - 0.1, 1.1 * 0.5, -0.7, 1 / 3, 7 / 2.0, -0.0, -(0.1 + 0.2)],
    }
}

struct <T> Wide { var v: T; var k: [f64; 4] }
struct <T> Wide<*T> { var k: [f128; 4]; var v: *T }
struct WideOne { var k: [f64; 4] }
struct WideTwo { var k: [f128; 4] }

fn <T> wide(t: T) -> Wide<T> {
    return Wide<T> { v: t, k: [0.1 * 3, 0.3 - 0.1, 0.1, 2.5 * 2] }
}

struct <T> Whole { var v: T; var k: [i64; 8] }
struct <T> Whole<*T> { var k: [i32; 8]; var v: *T }
struct WholeOne { var k: [i64; 8] }
struct WholeTwo { var k: [i32; 8] }

fn <T> whole(t: T) -> Whole<T> {
    return Whole<T> {
        v: t,
        k: [1 << 20, 5 - 9, ~7, 7 / 2, -7 % 4, 12 & 10 | 1, 3 ^ 5, -(100 * 1000)],
    }
}

struct <T> Mixed { var v: T; var k: [i32; 4] }
struct <T> Mixed<*T> { var k: [f64; 4]; var v: *T }
struct MixedOne { var k: [i32; 4] }
struct MixedTwo { var k: [f64; 4] }

fn <T> mixed(t: T) -> Mixed<T> {
    return Mixed<T> { v: t, k: [7 / 2, 3 * 100, -8 / 3, 6 - 2] }
}

struct <T> Narrow { var v: T; var k: [u32; 4] }
struct <T> Narrow<*T> { var k: [u8; 4]; var v: *T }
struct NarrowOne { var k: [u32; 4] }
struct NarrowTwo { var k: [u8; 4] }

fn <T> narrow(t: T) -> Narrow<T> {
    return Narrow<T> { v: t, k: [255, 200 + 55, 1 << 7, 250 - 249] }
}

fn main() -> i32 {
    var y: i32 = 3
    var frac_one = FracOne {
        k: [0.1 * 3, 0.3 - 0.1, 1.1 * 0.5, -0.7, 1 / 3, 7 / 2.0, -0.0, -(0.1 + 0.2)],
    }

    var frac_two = FracTwo {
        k: [0.1 * 3, 0.3 - 0.1, 1.1 * 0.5, -0.7, 1 / 3, 7 / 2.0, -0.0, -(0.1 + 0.2)],
    }

    var frac_a = frac(1)
    var frac_b = frac(&y)
    println(
        f"{frac_one.k[0]} {frac_one.k[1]} {frac_one.k[2]} {frac_one.k[3]} {frac_one.k[4]} {frac_one.k[5]} {frac_one.k[6]} {frac_one.k[7]} | {frac_a.k[0]} {frac_a.k[1]} {frac_a.k[2]} {frac_a.k[3]} {frac_a.k[4]} {frac_a.k[5]} {frac_a.k[6]} {frac_a.k[7]}",
    )

    println(
        f"{frac_two.k[0]} {frac_two.k[1]} {frac_two.k[2]} {frac_two.k[3]} {frac_two.k[4]} {frac_two.k[5]} {frac_two.k[6]} {frac_two.k[7]} | {frac_b.k[0]} {frac_b.k[1]} {frac_b.k[2]} {frac_b.k[3]} {frac_b.k[4]} {frac_b.k[5]} {frac_b.k[6]} {frac_b.k[7]}",
    )

    var wide_one = WideOne { k: [0.1 * 3, 0.3 - 0.1, 0.1, 2.5 * 2] }
    var wide_two = WideTwo { k: [0.1 * 3, 0.3 - 0.1, 0.1, 2.5 * 2] }
    var wide_a   = wide(1)
    var wide_b   = wide(&y)
    println(
        f"{wide_one.k[0]} {wide_one.k[1]} {wide_one.k[2]} {wide_one.k[3]} | {wide_a.k[0]} {wide_a.k[1]} {wide_a.k[2]} {wide_a.k[3]}",
    )

    println(
        f"{wide_two.k[0]} {wide_two.k[1]} {wide_two.k[2]} {wide_two.k[3]} | {wide_b.k[0]} {wide_b.k[1]} {wide_b.k[2]} {wide_b.k[3]}",
    )

    var whole_one = WholeOne {
        k: [1 << 20, 5 - 9, ~7, 7 / 2, -7 % 4, 12 & 10 | 1, 3 ^ 5, -(100 * 1000)],
    }

    var whole_two = WholeTwo {
        k: [1 << 20, 5 - 9, ~7, 7 / 2, -7 % 4, 12 & 10 | 1, 3 ^ 5, -(100 * 1000)],
    }

    var whole_a = whole(1)
    var whole_b = whole(&y)
    println(
        f"{whole_one.k[0]} {whole_one.k[1]} {whole_one.k[2]} {whole_one.k[3]} {whole_one.k[4]} {whole_one.k[5]} {whole_one.k[6]} {whole_one.k[7]} | {whole_a.k[0]} {whole_a.k[1]} {whole_a.k[2]} {whole_a.k[3]} {whole_a.k[4]} {whole_a.k[5]} {whole_a.k[6]} {whole_a.k[7]}",
    )

    println(
        f"{whole_two.k[0]} {whole_two.k[1]} {whole_two.k[2]} {whole_two.k[3]} {whole_two.k[4]} {whole_two.k[5]} {whole_two.k[6]} {whole_two.k[7]} | {whole_b.k[0]} {whole_b.k[1]} {whole_b.k[2]} {whole_b.k[3]} {whole_b.k[4]} {whole_b.k[5]} {whole_b.k[6]} {whole_b.k[7]}",
    )

    var mixed_one = MixedOne { k: [7 / 2, 3 * 100, -8 / 3, 6 - 2] }
    var mixed_two = MixedTwo { k: [7 / 2, 3 * 100, -8 / 3, 6 - 2] }
    var mixed_a   = mixed(1)
    var mixed_b   = mixed(&y)
    println(
        f"{mixed_one.k[0]} {mixed_one.k[1]} {mixed_one.k[2]} {mixed_one.k[3]} | {mixed_a.k[0]} {mixed_a.k[1]} {mixed_a.k[2]} {mixed_a.k[3]}",
    )

    println(
        f"{mixed_two.k[0]} {mixed_two.k[1]} {mixed_two.k[2]} {mixed_two.k[3]} | {mixed_b.k[0]} {mixed_b.k[1]} {mixed_b.k[2]} {mixed_b.k[3]}",
    )

    var narrow_one = NarrowOne { k: [255, 200 + 55, 1 << 7, 250 - 249] }
    var narrow_two = NarrowTwo { k: [255, 200 + 55, 1 << 7, 250 - 249] }
    var narrow_a   = narrow(1)
    var narrow_b   = narrow(&y)
    println(
        f"{narrow_one.k[0]} {narrow_one.k[1]} {narrow_one.k[2]} {narrow_one.k[3]} | {narrow_a.k[0]} {narrow_a.k[1]} {narrow_a.k[2]} {narrow_a.k[3]}",
    )

    println(
        f"{narrow_two.k[0]} {narrow_two.k[1]} {narrow_two.k[2]} {narrow_two.k[3]} | {narrow_b.k[0]} {narrow_b.k[1]} {narrow_b.k[2]} {narrow_b.k[3]}",
    )

    return 0
}

// OUT:      0.3 0.20000002 0.55 -0.7 0.33333334 3.5 -0 -0.3 | 0.3 0.20000002 0.55 -0.7 0.33333334 3.5 -0 -0.3
// OUT-NEXT: 0.30000000000000004 0.19999999999999998 0.55 -0.7 0.3333333333333333 3.5 -0 -0.30000000000000004 | 0.30000000000000004 0.19999999999999998 0.55 -0.7 0.3333333333333333 3.5 -0 -0.30000000000000004
// OUT-NEXT: 0.30000000000000004 0.19999999999999998 0.1 5 | 0.30000000000000004 0.19999999999999998 0.1 5
// OUT-NEXT: 0.30000000000000000000000000000000004 0.19999999999999999999999999999999999 0.1 5 | 0.30000000000000000000000000000000004 0.19999999999999999999999999999999999 0.1 5
// OUT-NEXT: 1048576 -4 -8 3 -3 9 6 -100000 | 1048576 -4 -8 3 -3 9 6 -100000
// OUT-NEXT: 1048576 -4 -8 3 -3 9 6 -100000 | 1048576 -4 -8 3 -3 9 6 -100000
// OUT-NEXT: 3 300 -2 4 | 3 300 -2 4
// OUT-NEXT: 3.5 300 -2.6666666666666665 4 | 3.5 300 -2.6666666666666665 4
// OUT-NEXT: 255 255 128 1 | 255 255 128 1
// OUT-NEXT: 255 255 128 1 | 255 255 128 1

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
