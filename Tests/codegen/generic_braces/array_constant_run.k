// The numbers of an array literal in braces of a generic body are worked out in
// the element type of the class that serves the instance, as the same braces at
// the concrete type have them: a fraction, a sum, a quotient, a wrap, one in an
// arm, a repeated one, an array in an array, an array sized by a value
// parameter, and an array in the braces of a record that is an element itself.
// A value known only at run time keeps its value and its turn.

import std::io::println

struct <T> F { var a: [f32; 2] }
struct <T> F<*T> { var a: [f64; 2] }
struct <T> I { var a: [i32; 2] }
struct <T> I<*T> { var a: [i64; 2] }
struct <T> W { var a: [i32; 2] }
struct <T> W<*T> { var a: [f64; 2] }
struct <T> O { var a: [i32; 2] }
struct <T> O<*T> { var a: [i64?; 2] }
struct <T> N { var a: [[f32; 2]; 2] }
struct <T> N<*T> { var a: [[f64; 2]; 2] }
struct <T, eval K: usize> P { var a: [f32; K]; var k: i32 = 0 }
struct <T, eval K: usize> P<*T, K> { var k: i32 = 0; var a: [f64; K] }
struct <T> U { var a: [f32; 1] }
struct <T> U<*T> { var a: [T; 1] }
struct <T> L { var a: [U<T>; 1] }

fn say(n: i32) -> i32 {
    println(f"say {n}")
    return n
}

fn <T> two(t: T, q: i32) -> F<T> {
    return F<T> { a: [0.1, 0.3 - 0.1] }
}

fn <T> arm(t: T, q: i32) -> F<T> {
    return F<T> { a: [if (q > 0) => 0.1 else => 0.2, -0.7] }
}

fn <T> repeat(t: T, q: i32) -> F<T> {
    return F<T> { a: [0.3; 2] }
}

fn <T> small(t: T, q: i32) -> F<T> {
    return F<T> { a: [1, 127] }
}

fn <T> nested(t: T, q: i32) -> N<T> {
    return N<T> { a: [[0.1, 0.2], [0.3, 0.7]] }
}

fn <T> whole(t: T, q: i32) -> I<T> {
    return I<T> { a: [2147483647 + 1, 7 / 2] }
}

fn <T> run(t: T, q: i32) -> I<T> {
    return I<T> { a: [say(q), say(q + 1)] }
}

fn <T> many(t: T, q: i32) -> I<T> {
    return I<T> { a: [128; 2] }
}

fn <T> mixed(t: T, q: i32) -> W<T> {
    return W<T> { a: [7 / 2, say(q)] }
}

fn <T> zero(t: T, q: i32) -> W<T> {
    return W<T> { a: [0; 2] }
}

fn <T> points(t: T, q: i32) -> F<T> {
    return F<T> { a: [0.0, 2.0] }
}

fn <T> maybe(t: T, q: i32) -> O<T> {
    return O<T> { a: [0, 1] }
}

fn <T> sized(t: T, q: i32) -> P<T, 2> {
    return P<T, 2> { a: [0.1, 0.2], k: q }
}

fn <T> element(t: T, q: i32) -> L<T> {
    return L<T> { a: [U<T> { a: [0.1] }] }
}

fn main() -> i32 {
    var x: f64 = 5.0

    var i_two = two(1, 5)
    println(f"two {i_two.a[0]} {i_two.a[1]}")
    var i_arm = arm(1, 5)
    println(f"arm {i_arm.a[0]} {i_arm.a[1]}")
    var i_repeat = repeat(1, 5)
    println(f"repeat {i_repeat.a[0]} {i_repeat.a[1]}")
    var i_small = small(1, 5)
    println(f"small {i_small.a[0]} {i_small.a[1]}")
    var i_nested = nested(1, 5)
    println(
        f"nested {i_nested.a[0][0]} {i_nested.a[0][1]} {i_nested.a[1][0]} {i_nested.a[1][1]}",
    )

    var i_whole = whole(1, 5)
    println(f"whole {i_whole.a[0]} {i_whole.a[1]}")
    var i_run = run(1, 5)
    println(f"run {i_run.a[0]} {i_run.a[1]}")
    var i_many = many(1, 5)
    println(f"many {i_many.a[0]} {i_many.a[1]}")
    var i_mixed = mixed(1, 5)
    println(f"mixed {i_mixed.a[0]} {i_mixed.a[1]}")
    var i_zero = zero(1, 5)
    println(f"zero {i_zero.a[0]} {i_zero.a[1]}")
    var i_points = points(1, 5)
    println(f"points {i_points.a[0]} {i_points.a[1]}")
    var i_maybe = maybe(1, 5)
    println(f"maybe {i_maybe.a[0]} {i_maybe.a[1]}")
    var i_sized = sized(1, 5)
    println(f"sized {i_sized.a[0]} {i_sized.a[1]} {i_sized.k}")
    var i_element = element(1, 5)
    println(f"element {i_element.a[0].a[0]}")
    var p_two = two(&x, 5)
    println(f"two {p_two.a[0]} {p_two.a[1]}")
    var p_arm = arm(&x, 5)
    println(f"arm {p_arm.a[0]} {p_arm.a[1]}")
    var p_repeat = repeat(&x, 5)
    println(f"repeat {p_repeat.a[0]} {p_repeat.a[1]}")
    var p_small = small(&x, 5)
    println(f"small {p_small.a[0]} {p_small.a[1]}")
    var p_nested = nested(&x, 5)
    println(
        f"nested {p_nested.a[0][0]} {p_nested.a[0][1]} {p_nested.a[1][0]} {p_nested.a[1][1]}",
    )

    var p_whole = whole(&x, 5)
    println(f"whole {p_whole.a[0]} {p_whole.a[1]}")
    var p_run = run(&x, 5)
    println(f"run {p_run.a[0]} {p_run.a[1]}")
    var p_many = many(&x, 5)
    println(f"many {p_many.a[0]} {p_many.a[1]}")
    var p_mixed = mixed(&x, 5)
    println(f"mixed {p_mixed.a[0]} {p_mixed.a[1]}")
    var p_zero = zero(&x, 5)
    println(f"zero {p_zero.a[0]} {p_zero.a[1]}")
    var p_points = points(&x, 5)
    println(f"points {p_points.a[0]} {p_points.a[1]}")
    var p_maybe = maybe(&x, 5)
    println(f"maybe {p_maybe.a[0] ?? 9} {p_maybe.a[1] ?? 9}")
    var p_sized = sized(&x, 5)
    println(f"sized {p_sized.a[0]} {p_sized.a[1]} {p_sized.k}")
    var p_element = element(&x, 5)
    println(f"element {p_element.a[0].a[0]}")
    return 0
}

// OUT:      two 0.1 0.20000002
// OUT-NEXT: arm 0.1 -0.7
// OUT-NEXT: repeat 0.3 0.3
// OUT-NEXT: small 1 127
// OUT-NEXT: nested 0.1 0.2 0.3 0.7
// OUT-NEXT: whole -2147483648 3
// OUT-NEXT: say 5
// OUT-NEXT: say 6
// OUT-NEXT: run 5 6
// OUT-NEXT: many 128 128
// OUT-NEXT: say 5
// OUT-NEXT: mixed 3 5
// OUT-NEXT: zero 0 0
// OUT-NEXT: points 0 2
// OUT-NEXT: maybe 0 1
// OUT-NEXT: sized 0.1 0.2 5
// OUT-NEXT: element 0.1
// OUT-NEXT: two 0.1 0.19999999999999998
// OUT-NEXT: arm 0.1 -0.7
// OUT-NEXT: repeat 0.3 0.3
// OUT-NEXT: small 1 127
// OUT-NEXT: nested 0.1 0.2 0.3 0.7
// OUT-NEXT: whole 2147483648 3
// OUT-NEXT: say 5
// OUT-NEXT: say 6
// OUT-NEXT: run 5 6
// OUT-NEXT: many 128 128
// OUT-NEXT: say 5
// OUT-NEXT: mixed 3.5 5
// OUT-NEXT: zero 0 0
// OUT-NEXT: points 0 2
// OUT-NEXT: maybe 0 1
// OUT-NEXT: sized 0.1 0.2 5
// OUT-NEXT: element 0.1

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
