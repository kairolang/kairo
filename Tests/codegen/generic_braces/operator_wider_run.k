// A wider field of a specialization takes an operator of braces in a generic body
// where the first declaration's type works it out to the same number: whole numbers
// that cannot wrap, and fractions that no step rounds. A row is the value from braces
// on the concrete type, then from the same braces in the generic body. What a typed
// number gives, and a cast, is worked out in that type for both: it wraps in each.

import std::io::println

struct Bad { }

fn check(q: i32) panic(Bad) -> bool {
    if q == 9 {
        panic Bad { }
    }

    return q == 1
}

struct <T> Real { var v: T; var k: f64 }
struct <T> Real<*T> { var v: *T; var k: f256 }
struct <T> Half { var v: T; var k: f32 }
struct <T> Half<*T> { var v: *T; var k: f64 }
struct <T> Whole { var v: T; var k: i32 }
struct <T> Whole<*T> { var v: *T; var k: i64 }
struct <T> Part { var v: T; var k: i32 }
struct <T> Part<*T> { var v: *T; var k: f64 }

struct AloneReal { var k: f256 }
struct AloneHalf { var k: f64 }
struct AloneWhole { var k: i64 }
struct AlonePart { var k: f64 }

fn tried_alone(q: i32) -> AloneReal {
    return AloneReal { k: 1 + (try (if check(q) => 0.5 else => 0.25) catch => 2) }
}

fn <T> tried(t: T, q: i32) -> Real<T> {
    return Real<T> { v: t, k: 1 + (try (if check(q) => 0.5 else => 0.25) catch => 2) }
}

fn either_alone(q: i32) -> AloneWhole {
    return AloneWhole { k: 1 + (if q == 1 => 2 else => 3) }
}

fn <T> either(t: T, q: i32) -> Whole<T> {
    return Whole<T> { v: t, k: 1 + (if q == 1 => 2 else => 3) }
}

fn matched_alone(q: i32) -> AloneWhole {
    return AloneWhole { k: -(match q { case 1 => 200 default => 3000000 }) * 7 }
}

fn <T> matched(t: T, q: i32) -> Whole<T> {
    return Whole<T> { v: t, k: -(match q { case 1 => 200 default => 3000000 }) * 7 }
}

fn small_alone(q: i32) -> AloneWhole {
    return AloneWhole { k: 1000 + (if q == 1 => 5 as i8 else => 2) }
}

fn <T> small(t: T, q: i32) -> Whole<T> {
    return Whole<T> { v: t, k: 1000 + (if q == 1 => 5 as i8 else => 2) }
}

fn shifted_alone(q: i32) -> AloneWhole {
    return AloneWhole { k: (if q == 1 => 1 else => 2) << 20 }
}

fn <T> shifted(t: T, q: i32) -> Whole<T> {
    return Whole<T> { v: t, k: (if q == 1 => 1 else => 2) << 20 }
}

fn quotient_alone(q: i32) -> AloneWhole {
    return AloneWhole { k: -7 / (if q == 1 => 2 else => 3) }
}

fn <T> quotient(t: T, q: i32) -> Whole<T> {
    return Whole<T> { v: t, k: -7 / (if q == 1 => 2 else => 3) }
}

fn divided_alone(q: i32) -> AloneWhole {
    return AloneWhole { k: 100 / (if q < 9 => q else => 7) }
}

fn <T> divided(t: T, q: i32) -> Whole<T> {
    return Whole<T> { v: t, k: 100 / (if q < 9 => q else => 7) }
}

fn rest_alone(q: i32) -> AloneWhole {
    return AloneWhole { k: 100 % (if q < 9 => q else => 7) }
}

fn <T> rest(t: T, q: i32) -> Whole<T> {
    return Whole<T> { v: t, k: 100 % (if q < 9 => q else => 7) }
}

fn masked_alone(q: i32) -> AloneWhole {
    return AloneWhole { k: (if q == 1 => 12 else => 10) & 6 }
}

fn <T> masked(t: T, q: i32) -> Whole<T> {
    return Whole<T> { v: t, k: (if q == 1 => 12 else => 10) & 6 }
}

fn own_alone(q: i32) -> AloneWhole {
    return AloneWhole { k: q + 5 }
}

fn <T> own(t: T, q: i32) -> Whole<T> {
    return Whole<T> { v: t, k: q + 5 }
}

fn real_alone(q: i32) -> AlonePart {
    return AlonePart { k: 3 * (if q == 1 => 2 else => 5) }
}

fn <T> real(t: T, q: i32) -> Part<T> {
    return Part<T> { v: t, k: 3 * (if q == 1 => 2 else => 5) }
}

fn lone_alone(q: i32) -> AloneHalf {
    return AloneHalf { k: 0.1 }
}

fn <T> lone(t: T, q: i32) -> Half<T> {
    return Half<T> { v: t, k: 0.1 }
}

fn arms_alone(q: i32) -> AloneHalf {
    return AloneHalf { k: if q == 1 => 0.2 else => 0.3 }
}

fn <T> arms(t: T, q: i32) -> Half<T> {
    return Half<T> { v: t, k: if q == 1 => 0.2 else => 0.3 }
}

fn fraction_alone(q: i32) -> AloneHalf {
    return AloneHalf { k: 0.75 * (if q == 1 => 0.5 else => -4) }
}

fn <T> fraction(t: T, q: i32) -> Half<T> {
    return Half<T> { v: t, k: 0.75 * (if q == 1 => 0.5 else => -4) }
}

fn wrapped_alone(q: i32) -> AloneWhole {
    return AloneWhole { k: 1 + (i32::MAX - 9 + q) }
}

fn <T> wrapped(t: T, q: i32) -> Whole<T> {
    return Whole<T> { v: t, k: 1 + (i32::MAX - 9 + q) }
}

fn single_alone(q: i32) -> AloneHalf {
    return AloneHalf { k: 1.0 + (q as f32) / 10.0 }
}

fn <T> single(t: T, q: i32) -> Half<T> {
    return Half<T> { v: t, k: 1.0 + (q as f32) / 10.0 }
}

fn cast_shift_alone(q: i32) -> AloneWhole {
    return AloneWhole { k: (1 << (q + 26)) as i32 }
}

fn <T> cast_shift(t: T, q: i32) -> Whole<T> {
    return Whole<T> { v: t, k: (1 << (q + 26)) as i32 }
}

fn cast_arm_alone(q: i32) -> AloneWhole {
    return AloneWhole { k: (1 + (if q == 9 => i32::MAX else => 2)) as i32 }
}

fn <T> cast_arm(t: T, q: i32) -> Whole<T> {
    return Whole<T> { v: t, k: (1 + (if q == 9 => i32::MAX else => 2)) as i32 }
}

fn cast_try_alone(q: i32) -> AloneHalf {
    return AloneHalf { k: (1 + (try (if check(q) => 0.2 else => 0.3) catch => 0.1)) as f32 }
}

fn <T> cast_try(t: T, q: i32) -> Half<T> {
    return Half<T> { v: t, k: (1 + (try (if check(q) => 0.2 else => 0.3) catch => 0.1)) as f32 }
}

fn main() -> i32 {
    var y: i32 = 3
    for q in [1, 5, 9] {
        println(f"tried {tried_alone(q).k} {tried(&y, q).k}")
        println(f"either {either_alone(q).k} {either(&y, q).k}")
        println(f"matched {matched_alone(q).k} {matched(&y, q).k}")
        println(f"small {small_alone(q).k} {small(&y, q).k}")
        println(f"shifted {shifted_alone(q).k} {shifted(&y, q).k}")
        println(f"quotient {quotient_alone(q).k} {quotient(&y, q).k}")
        println(f"divided {divided_alone(q).k} {divided(&y, q).k}")
        println(f"rest {rest_alone(q).k} {rest(&y, q).k}")
        println(f"masked {masked_alone(q).k} {masked(&y, q).k}")
        println(f"own {own_alone(q).k} {own(&y, q).k}")
        println(f"real {real_alone(q).k} {real(&y, q).k}")
        println(f"lone {lone_alone(q).k} {lone(&y, q).k}")
        println(f"arms {arms_alone(q).k} {arms(&y, q).k}")
        println(f"fraction {fraction_alone(q).k} {fraction(&y, q).k}")
        println(f"wrapped {wrapped_alone(q).k} {wrapped(&y, q).k}")
        println(f"single {single_alone(q).k} {single(&y, q).k}")
        println(f"cast_shift {cast_shift_alone(q).k} {cast_shift(&y, q).k}")
        println(f"cast_arm {cast_arm_alone(q).k} {cast_arm(&y, q).k}")
        println(f"cast_try {cast_try_alone(q).k} {cast_try(&y, q).k}")
    }

    return 0
}

// OUT:      tried 1.5 1.5
// OUT-NEXT: either 3 3
// OUT-NEXT: matched -1400 -1400
// OUT-NEXT: small 1005 1005
// OUT-NEXT: shifted 1048576 1048576
// OUT-NEXT: quotient -3 -3
// OUT-NEXT: divided 100 100
// OUT-NEXT: rest 0 0
// OUT-NEXT: masked 4 4
// OUT-NEXT: own 6 6
// OUT-NEXT: real 6 6
// OUT-NEXT: lone 0.1 0.1
// OUT-NEXT: arms 0.2 0.2
// OUT-NEXT: fraction 0.375 0.375
// OUT-NEXT: wrapped 2147483640 2147483640
// OUT-NEXT: single 1.100000023841858 1.100000023841858
// OUT-NEXT: cast_shift 134217728 134217728
// OUT-NEXT: cast_arm 3 3
// OUT-NEXT: cast_try 1.2000000476837158 1.2000000476837158
// OUT-NEXT: tried 1.25 1.25
// OUT-NEXT: either 4 4
// OUT-NEXT: matched -21000000 -21000000
// OUT-NEXT: small 1002 1002
// OUT-NEXT: shifted 2097152 2097152
// OUT-NEXT: quotient -2 -2
// OUT-NEXT: divided 20 20
// OUT-NEXT: rest 0 0
// OUT-NEXT: masked 2 2
// OUT-NEXT: own 10 10
// OUT-NEXT: real 15 15
// OUT-NEXT: lone 0.1 0.1
// OUT-NEXT: arms 0.3 0.3
// OUT-NEXT: fraction -3 -3
// OUT-NEXT: wrapped 2147483644 2147483644
// OUT-NEXT: single 1.5 1.5
// OUT-NEXT: cast_shift -2147483648 -2147483648
// OUT-NEXT: cast_arm 3 3
// OUT-NEXT: cast_try 1.2999999523162842 1.2999999523162842
// OUT-NEXT: tried 3 3
// OUT-NEXT: either 4 4
// OUT-NEXT: matched -21000000 -21000000
// OUT-NEXT: small 1002 1002
// OUT-NEXT: shifted 2097152 2097152
// OUT-NEXT: quotient -2 -2
// OUT-NEXT: divided 14 14
// OUT-NEXT: rest 2 2
// OUT-NEXT: masked 2 2
// OUT-NEXT: own 14 14
// OUT-NEXT: real 15 15
// OUT-NEXT: lone 0.1 0.1
// OUT-NEXT: arms 0.3 0.3
// OUT-NEXT: fraction -3 -3
// OUT-NEXT: wrapped -2147483648 -2147483648
// OUT-NEXT: single 1.899999976158142 1.899999976158142
// OUT-NEXT: cast_shift 8 8
// OUT-NEXT: cast_arm -2147483648 -2147483648
// OUT-NEXT: cast_try 1.100000023841858 1.100000023841858

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
