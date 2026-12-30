// Operators on constants and choices between constants in braces of a generic body,
// for a field that is wider in the specialization: the number is the one both types
// come to, for each arm. The constants are literals, operators on them, names of
// `eval` constants, literals with a suffix, casts and limits. A shift's
// count past the width of both types is the same one in them. The last rows are
// nine choices, with ten different results and with 512.

import std::io::println

eval SIX       = 6
eval NINE: i32 = 9
eval HALF: f32 = 0.5

struct <T> Whole { var v: T; var k: i32 }
struct <T> Whole<*T> { var v: *T; var k: i64 }
struct <T> Part { var v: T; var k: i32 }
struct <T> Part<*T> { var v: *T; var k: f64 }
struct <T> Half { var v: T; var k: f32 }
struct <T> Half<*T> { var v: *T; var k: f64 }
struct <T> Single { var v: T; var k: i32 }
struct <T> Single<*T> { var v: *T; var k: f32 }
struct <T> Small { var v: T; var k: i8 }
struct <T> Small<*T> { var v: *T; var k: i32 }

fn <T> quotient(t: T, b: bool) -> Part<T> {
    return Part<T> { v: t, k: 1 + (if b => 10 / (3 - 1) else => 4) }
}

fn <T> even(t: T, b: bool, c: bool) -> Part<T> {
    return Part<T> { v: t, k: (if b => -128 else => 6) / (if c => -1 else => 2) }
}

fn <T> right(t: T, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: 7 >> (if b => 1 else => 2) }
}

fn <T> left(t: T, b: bool, c: bool) -> Whole<T> {
    return Whole<T> { v: t, k: (if b => 5 else => -4) << (if c => 2 else => 3) }
}

fn <T> matched(t: T, q: i32) -> Whole<T> {
    return Whole<T> { v: t, k: -64 >> (match q { case 1 => 9 default => 3 }) }
}

fn <T> past(t: T, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: 1 << (if b => 70 else => 3) }
}

fn <T> named(t: T, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: 1 + (if b => SIX else => 3) }
}

fn <T> either(t: T, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: NINE - (if b => SIX * 2 else => (if b => 1 else => 3)) }
}

fn <T> negated(t: T, b: bool) -> Part<T> {
    return Part<T> { v: t, k: -(if b => SIX else => 3) }
}

fn <T> remainder(t: T, b: bool, c: bool) -> Whole<T> {
    return Whole<T> { v: t, k: (if b => -128 else => 3) % (if c => -1 else => 2) }
}

fn <T> fraction(t: T, b: bool) -> Half<T> {
    return Half<T> { v: t, k: 1.5 + (if b => HALF else => 0.25) }
}

fn <T> thirds(t: T, b: bool) -> Half<T> {
    return Half<T> { v: t, k: (if b => 1 else => 2) / 3 * 3 }
}

fn <T> single(t: T, b: bool) -> Single<T> {
    return Single<T> { v: t, k: 20000000 * (if b => 1 else => 2) }
}

fn <T> suffixed(t: T, b: bool) -> Small<T> {
    return Small<T> { v: t, k: 1i8 + (if b => 2 else => 3) }
}

fn <T> converted(t: T, b: bool) -> Small<T> {
    return Small<T> { v: t, k: (1 as i8) + (if b => 2 else => 3) }
}

fn <T> most(t: T, b: bool) -> Small<T> {
    return Small<T> { v: t, k: i8::MAX - (if b => 2 else => 3) }
}

fn <T> largest(t: T, b: bool) -> Half<T> {
    return Half<T> { v: t, k: f32::MAX / (if b => 2 else => 4) }
}

fn <T> nine(t: T, q: i32) -> Whole<T> {
    return Whole<T> {
        v: t,
        k: 100000 >> ((if q > 0 => 1 else => 0)
            + (if q > 1 => 1 else => 0)
            + (if q > 2 => 1 else => 0)
            + (if q > 3 => 1 else => 0)
            + (if q > 4 => 1 else => 0)
            + (if q > 5 => 1 else => 0)
            + (if q > 6 => 1 else => 0)
            + (if q > 7 => 1 else => 0)
            + (if q > 8 => 1 else => 0)),
    }
}

fn <T> many(t: T, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        k: 0.5
            + (if q > 0 => 1 else => 0)
            + (if q > 1 => 2 else => 0)
            + (if q > 2 => 4 else => 0)
            + (if q > 3 => 8 else => 0)
            + (if q > 4 => 16 else => 0)
            + (if q > 5 => 32 else => 0)
            + (if q > 6 => 64 else => 0)
            + (if q > 7 => 128 else => 0)
            + (if q > 8 => 256 else => 0),
    }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"quotient {quotient(&y, true).k} {quotient(&y, false).k}")
    println(
        f"even {even(&y, true, true).k} {even(&y, true, false).k} {even(&y, false, true).k} {even(&y, false, false).k}",
    )

    println(f"right {right(&y, true).k} {right(&y, false).k}")
    println(
        f"left {left(&y, true, true).k} {left(&y, true, false).k} {left(&y, false, true).k} {left(&y, false, false).k}",
    )

    println(f"matched {matched(&y, 1).k} {matched(&y, 2).k}")
    println(f"past {past(&y, true).k} {past(&y, false).k}")
    println(f"named {named(&y, true).k} {named(&y, false).k}")
    println(f"either {either(&y, true).k} {either(&y, false).k}")
    println(f"negated {negated(&y, true).k} {negated(&y, false).k}")
    println(
        f"remainder {remainder(&y, true, true).k} {remainder(&y, true, false).k} {remainder(&y, false, true).k} {remainder(&y, false, false).k}",
    )

    println(f"fraction {fraction(&y, true).k} {fraction(&y, false).k}")
    println(f"thirds {thirds(&y, true).k} {thirds(&y, false).k}")
    println(f"single {single(&y, true).k} {single(&y, false).k}")
    println(f"suffixed {suffixed(&y, true).k} {suffixed(&y, false).k}")
    println(f"converted {converted(&y, true).k} {converted(&y, false).k}")
    println(f"most {most(&y, true).k} {most(&y, false).k}")
    println(f"largest {largest(&y, true).k} {largest(&y, false).k}")
    println(f"nine {nine(&y, 0).k} {nine(&y, 4).k} {nine(&y, 9).k}")
    println(f"many {many(&y, 0).k} {many(&y, 4).k} {many(&y, 9).k}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      quotient 6 5
// OUT-NEXT: even 128 -64 -6 3
// OUT-NEXT: right 3 1
// OUT-NEXT: left 20 40 -16 -32
// OUT-NEXT: matched -1 -8
// OUT-NEXT: past 64 8
// OUT-NEXT: named 7 4
// OUT-NEXT: either -3 6
// OUT-NEXT: negated -6 -3
// OUT-NEXT: remainder 0 0 0 1
// OUT-NEXT: fraction 2 1.75
// OUT-NEXT: thirds 1 2
// OUT-NEXT: single 20000000 40000000
// OUT-NEXT: suffixed 3 4
// OUT-NEXT: converted 3 4
// OUT-NEXT: most 125 124
// OUT-NEXT: largest 1.7014117331926443e+38 8.5070586659632215e+37
// OUT-NEXT: nine 100000 6250 195
// OUT-NEXT: many 0.5 15.5 511.5
