// A list of constants in braces of a generic body: each is worked out in the type
// the field has at the instance, as braces on that type do, whether it is an
// operator on untyped numbers or a named constant with a type of its own. A row is
// the values from the braces on the concrete type, then from the generic body, for
// the first declaration and for the specialization.

import std::io::println

const K:     i32 = 107
const SMALL: i8  = -9
const R:     f32 = 0.1

struct <T> Frac { var k: [f32; 8] }
struct <T> Frac<*T> { var k: [f64; 8] }
struct FracOne { var k: [f32; 8] }
struct FracTwo { var k: [f64; 8] }

fn <T> frac(t: T) -> Frac<T> {
    return Frac<T> { k: [0.1 * 3, 0.3 - 0.1, 1.1 * 0.5, -0.7, 1 / 3, 7 / 2.0, -0.0, -(0.1 + 0.2)] }
}

struct <T> Wide { var k: [f64; 4] }
struct <T> Wide<*T> { var k: [f128; 4] }
struct WideOne { var k: [f64; 4] }
struct WideTwo { var k: [f128; 4] }

fn <T> wide(t: T) -> Wide<T> {
    return Wide<T> { k: [0.1 * 3, 0.3 - 0.1, 0.1, 2.5 * 2] }
}

struct <T> Whole { var k: [i64; 8] }
struct <T> Whole<*T> { var k: [i32; 8] }
struct WholeOne { var k: [i64; 8] }
struct WholeTwo { var k: [i32; 8] }

fn <T> whole(t: T) -> Whole<T> {
    return Whole<T> { k: [1 << 20, 5 - 9, ~7, 7 / 2, -7 % 4, 12 & 10 | 1, 3 ^ 5, -(100 * 1000)] }
}

struct <T> Mixed { var k: [i32; 4] }
struct <T> Mixed<*T> { var k: [f64; 4] }
struct MixedOne { var k: [i32; 4] }
struct MixedTwo { var k: [f64; 4] }

fn <T> mixed(t: T) -> Mixed<T> {
    return Mixed<T> { k: [7 / 2, 3 * 100, -8 / 3, 6 - 2] }
}

struct <T> Named { var k: [i64; 4] }
struct <T> Named<*T> { var k: [i32; 4] }
struct NamedOne { var k: [i64; 4] }
struct NamedTwo { var k: [i32; 4] }

fn <T> named(t: T) -> Named<T> {
    return Named<T> { k: [K, -K, K * 2 + 1, SMALL] }
}

struct <T> NamedReal { var k: [f64; 3] }
struct <T> NamedReal<*T> { var k: [f32; 3] }
struct NamedRealOne { var k: [f64; 3] }
struct NamedRealTwo { var k: [f32; 3] }

fn <T> namedreal(t: T) -> NamedReal<T> {
    return NamedReal<T> { k: [R, R * 2.0, -R] }
}

struct <T> May { var k: [i64?; 4] }
struct <T> May<*T> { var k: [i32?; 4] }
struct MayOne { var k: [i64?; 4] }
struct MayTwo { var k: [i32?; 4] }

fn <T> may(t: T) -> May<T> {
    return May<T> { k: [300, 1 + 2, K, -5] }
}

struct <T> MayReal { var k: [f32?; 3] }
struct <T> MayReal<*T> { var k: [f64?; 3] }
struct MayRealOne { var k: [f32?; 3] }
struct MayRealTwo { var k: [f64?; 3] }

fn <T> mayreal(t: T) -> MayReal<T> {
    return MayReal<T> { k: [0.1, 0.1 * 3, 2.5] }
}

struct <T> Tiny { var k: [f32; 4] }
struct <T> Tiny<*T> { var k: [f8e4m3; 4] }
struct TinyOne { var k: [f32; 4] }
struct TinyTwo { var k: [f8e4m3; 4] }

fn <T> tiny(t: T) -> Tiny<T> {
    return Tiny<T> { k: [1.5, 0.3, 2.5 * 2, 1 / 3] }
}

struct <T> Narrow { var k: [u32; 4] }
struct <T> Narrow<*T> { var k: [u8; 4] }
struct NarrowOne { var k: [u32; 4] }
struct NarrowTwo { var k: [u8; 4] }

fn <T> narrow(t: T) -> Narrow<T> {
    return Narrow<T> { k: [255, 200 + 55, 1 << 7, 250 - 249] }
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

    var named_one = NamedOne { k: [K, -K, K * 2 + 1, SMALL] }
    var named_two = NamedTwo { k: [K, -K, K * 2 + 1, SMALL] }
    var named_a   = named(1)
    var named_b   = named(&y)
    println(
        f"{named_one.k[0]} {named_one.k[1]} {named_one.k[2]} {named_one.k[3]} | {named_a.k[0]} {named_a.k[1]} {named_a.k[2]} {named_a.k[3]}",
    )

    println(
        f"{named_two.k[0]} {named_two.k[1]} {named_two.k[2]} {named_two.k[3]} | {named_b.k[0]} {named_b.k[1]} {named_b.k[2]} {named_b.k[3]}",
    )

    var namedreal_one = NamedRealOne { k: [R, R * 2.0, -R] }
    var namedreal_two = NamedRealTwo { k: [R, R * 2.0, -R] }
    var namedreal_a   = namedreal(1)
    var namedreal_b   = namedreal(&y)
    println(
        f"{namedreal_one.k[0]} {namedreal_one.k[1]} {namedreal_one.k[2]} | {namedreal_a.k[0]} {namedreal_a.k[1]} {namedreal_a.k[2]}",
    )

    println(
        f"{namedreal_two.k[0]} {namedreal_two.k[1]} {namedreal_two.k[2]} | {namedreal_b.k[0]} {namedreal_b.k[1]} {namedreal_b.k[2]}",
    )

    var may_one = MayOne { k: [300, 1 + 2, K, -5] }
    var may_two = MayTwo { k: [300, 1 + 2, K, -5] }
    var may_a   = may(1)
    var may_b   = may(&y)
    println(
        f"{may_one.k[0] ?? 0} {may_one.k[1] ?? 0} {may_one.k[2] ?? 0} {may_one.k[3] ?? 0} | {may_a.k[0] ?? 0} {may_a.k[1] ?? 0} {may_a.k[2] ?? 0} {may_a.k[3] ?? 0}",
    )

    println(
        f"{may_two.k[0] ?? 0} {may_two.k[1] ?? 0} {may_two.k[2] ?? 0} {may_two.k[3] ?? 0} | {may_b.k[0] ?? 0} {may_b.k[1] ?? 0} {may_b.k[2] ?? 0} {may_b.k[3] ?? 0}",
    )

    var mayreal_one = MayRealOne { k: [0.1, 0.1 * 3, 2.5] }
    var mayreal_two = MayRealTwo { k: [0.1, 0.1 * 3, 2.5] }
    var mayreal_a   = mayreal(1)
    var mayreal_b   = mayreal(&y)
    println(
        f"{mayreal_one.k[0] ?? 0} {mayreal_one.k[1] ?? 0} {mayreal_one.k[2] ?? 0} | {mayreal_a.k[0] ?? 0} {mayreal_a.k[1] ?? 0} {mayreal_a.k[2] ?? 0}",
    )

    println(
        f"{mayreal_two.k[0] ?? 0} {mayreal_two.k[1] ?? 0} {mayreal_two.k[2] ?? 0} | {mayreal_b.k[0] ?? 0} {mayreal_b.k[1] ?? 0} {mayreal_b.k[2] ?? 0}",
    )

    var tiny_one = TinyOne { k: [1.5, 0.3, 2.5 * 2, 1 / 3] }
    var tiny_two = TinyTwo { k: [1.5, 0.3, 2.5 * 2, 1 / 3] }
    var tiny_a   = tiny(1)
    var tiny_b   = tiny(&y)
    println(
        f"{tiny_one.k[0]} {tiny_one.k[1]} {tiny_one.k[2]} {tiny_one.k[3]} | {tiny_a.k[0]} {tiny_a.k[1]} {tiny_a.k[2]} {tiny_a.k[3]}",
    )

    println(
        f"{tiny_two.k[0]} {tiny_two.k[1]} {tiny_two.k[2]} {tiny_two.k[3]} | {tiny_b.k[0]} {tiny_b.k[1]} {tiny_b.k[2]} {tiny_b.k[3]}",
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
// OUT-NEXT: 107 -107 215 -9 | 107 -107 215 -9
// OUT-NEXT: 107 -107 215 -9 | 107 -107 215 -9
// OUT-NEXT: 0.10000000149011612 0.20000000298023224 -0.10000000149011612 | 0.10000000149011612 0.20000000298023224 -0.10000000149011612
// OUT-NEXT: 0.1 0.2 -0.1 | 0.1 0.2 -0.1
// OUT-NEXT: 300 3 107 -5 | 300 3 107 -5
// OUT-NEXT: 300 3 107 -5 | 300 3 107 -5
// OUT-NEXT: 0.1 0.3 2.5 | 0.1 0.3 2.5
// OUT-NEXT: 0.1 0.30000000000000004 2.5 | 0.1 0.30000000000000004 2.5
// OUT-NEXT: 1.5 0.3 5 0.33333334 | 1.5 0.3 5 0.33333334
// OUT-NEXT: 1.5 0.3 5 0.34 | 1.5 0.3 5 0.34
// OUT-NEXT: 255 255 128 1 | 255 255 128 1
// OUT-NEXT: 255 255 128 1 | 255 255 128 1

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
