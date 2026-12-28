// A value in braces of a generic body for a field of another number type in the
// specialization that serves an instance: what braces of the concrete type take
// builds, and has the value it has there. A wider field, and constants, each
// worked out in the type of the field.

import std::io::println

struct <T> Wider { var v: T; var k: i32 = 0 }
struct <T> Wider<*T> { var v: *T; var k: i64 = 0 }

fn <T> f_wider(t: T, q: i32) {
    var x = Wider<T> { v: t, k: q }
    println(f"wider {x.k}")
}

struct <T> Whole { var v: T; var k: i32 = 0 }
struct <T> Whole<*T> { var v: *T; var k: f64 = 0.0 }

fn <T> f_whole(t: T, q: i32) {
    var x = Whole<T> { v: t, k: q }
    println(f"whole {x.k}")
}

struct <T> Grow { var v: T; var k: f32 = 0.0 }
struct <T> Grow<*T> { var v: *T; var k: f64 = 0.0 }

fn <T> f_grow(t: T, q: i32) {
    var x = Grow<T> { v: t, k: q as f32 }
    println(f"grow {x.k}")
}

struct <T> Letter { var v: T; var k: char = 'a' }
struct <T> Letter<*T> { var v: *T; var k: u32 = 0 }

fn <T> f_letter(t: T, q: i32) {
    var x = Letter<T> { v: t, k: 'b' }
    println(f"letter {x.k as u32}")
}

struct <T> Match { var v: T; var k: i32 = 0 }
struct <T> Match<*T> { var v: *T; var k: i8 = 0 }

fn <T> f_match(t: T, q: i32) {
    var x = Match<T> { v: t, k: match q { case 5 => 1 default => 2 } }
    println(f"match {x.k}")
}

struct <T> If { var v: T; var k: i32 = 0 }
struct <T> If<*T> { var v: *T; var k: i8 = 0 }

fn <T> f_if(t: T, q: i32) {
    var x = If<T> { v: t, k: if (q == 5) => 1 else => 2 }
    println(f"if {x.k}")
}

struct <T> Third { var v: T; var k: f64 = 0.0 }
struct <T> Third<*T> { var v: *T? = &null; var k: f32 = 0.0 }

fn <T> f_third(t: T, q: i32) {
    var x = Third<T> { v: t, k: 1.0 / 3.0 }
    println(f"third {x.k}")
}

struct <T> Pick { var v: T; var k: f64 = 0.0 }
struct <T> Pick<*T> { var v: *T; var k: f32 = 0.0 }

fn <T> f_pick(t: T, q: i32) {
    var x = Pick<T> { v: t, k: if (q == 5) => 0.5 else => 0.25 }
    println(f"pick {x.k}")
}

struct <T> Some { var v: T; var k: f64 = 0.0 }
struct <T> Some<*T> { var v: *T; var k: f32 = 0.0 }

fn <T> f_some(t: T, q: i32) {
    var x = Some<T> { v: t, k: match q { case 5 => 0.5 default => 0.25 } }
    println(f"some {x.k}")
}

struct <T> Half { var v: T; var k: f64 = 0.0 }
struct <T> Half<*T> { var v: *T? = &null; var k: f32 = 0.0 }

fn <T> f_half(t: T, q: i32) {
    var x = Half<T> { v: t, k: 1 / 2 }
    println(f"half {x.k}")
}

struct <T> Less { var v: T; var k: i64 = 0 }
struct <T> Less<*T> { var v: *T? = &null; var k: i8 = 0 }

fn <T> f_less(t: T, q: i32) {
    var x = Less<T> { v: t, k: 4 - 6 }
    println(f"less {x.k}")
}

struct <T> Minus { var v: T; var k: i64 = 0 }
struct <T> Minus<*T> { var v: *T? = &null; var k: i8 = 0 }

fn <T> f_minus(t: T, q: i32) {
    var x = Minus<T> { v: t, k: -(4 * 2) }
    println(f"minus {x.k}")
}

struct <T> Flip { var v: T; var k: i64 = 0 }
struct <T> Flip<*T> { var v: *T? = &null; var k: i8 = 0 }

fn <T> f_flip(t: T, q: i32) {
    var x = Flip<T> { v: t, k: ~0 }
    println(f"flip {x.k}")
}

struct <T> Times { var v: T; var k: i64 = 0 }
struct <T> Times<*T> { var v: *T? = &null; var k: i8 = 0 }

fn <T> f_times(t: T, q: i32) {
    var x = Times<T> { v: t, k: 2 * -3 }
    println(f"times {x.k}")
}

struct <T> Over { var v: T; var k: i32 = 0 }
struct <T> Over<*T> { var v: *T? = &null; var k: i64 = 0 }

fn <T> f_over(t: T, q: i32) {
    var x = Over<T> { v: t, k: 10 / -2 }
    println(f"over {x.k}")
}

struct <T> OverSum { var v: T; var k: i32 = 0 }
struct <T> OverSum<*T> { var v: *T? = &null; var k: i64 = 0 }

fn <T> f_oversum(t: T, q: i32) {
    var x = OverSum<T> { v: t, k: 10 / (2 - 4) }
    println(f"oversum {x.k}")
}

struct <T> OverOne { var v: T; var k: i32 = 0 }
struct <T> OverOne<*T> { var v: *T? = &null; var k: i64 = 0 }

fn <T> f_overone(t: T, q: i32) {
    var x = OverOne<T> { v: t, k: 100 / -1 }
    println(f"overone {x.k}")
}

struct <T> Rest { var v: T; var k: i32 = 0 }
struct <T> Rest<*T> { var v: *T? = &null; var k: i64 = 0 }

fn <T> f_rest(t: T, q: i32) {
    var x = Rest<T> { v: t, k: 7 % -4 }
    println(f"rest {x.k}")
}

struct <T> Shift { var v: T; var k: i32 = 0 }
struct <T> Shift<*T> { var v: *T? = &null; var k: i8 = 0 }

fn <T> f_shift(t: T, q: i32) {
    var x = Shift<T> { v: t, k: -1 << 2 }
    println(f"shift {x.k}")
}

struct <T> Lone { var v: T; var k: i32 = 0 }
struct <T> Lone<*T> { var v: *T? = &null; var k: i8 = 0 }

fn <T> f_lone(t: T, q: i32) {
    var x = Lone<T> { v: t, k: ({ 5 }) }
    println(f"lone {x.k}")
}

struct <T> Wrap { var v: T; var k: i32 = 0 }
struct <T> Wrap<*T> { var v: *T; var k: i8 = 0 }

fn <T> f_wrap(t: T, q: i32) {
    var x = Wrap<T> { v: t, k: 100 + 100 }
    println(f"wrap {x.k}")
}

fn <T> all(t: T) {
    f_wider(t, 5)
    f_whole(t, 5)
    f_grow(t, 5)
    f_letter(t, 5)
    f_match(t, 5)
    f_if(t, 5)
    f_third(t, 5)
    f_pick(t, 5)
    f_some(t, 5)
    f_half(t, 5)
    f_less(t, 5)
    f_minus(t, 5)
    f_flip(t, 5)
    f_times(t, 5)
    f_over(t, 5)
    f_oversum(t, 5)
    f_overone(t, 5)
    f_rest(t, 5)
    f_shift(t, 5)
    f_lone(t, 5)
    f_wrap(t, 5)
}

// a value and what a call gives, in an arm and in a block too
struct <T> Fit { var v: T; var b: bool = false; var i: i64 = 0; var f: f64 = 0.0 }
struct <T> Fit<*T> { var v: *T; var f: f32 = 0.0; var i: i32 = 0; var b: bool = false }

fn other(b: bool) -> bool {
    return !b
}

fn next(i: i32) -> i32 {
    return i + 1
}

fn twice(f: f32) -> f32 {
    return f * 2.0
}

fn <T> plain(t: T, b: bool, i: i32, f: f32) -> Fit<T> {
    return Fit<T> { v: t, b: b, i: i, f: f }
}

fn <T> picked(t: T, b: bool, i: i32, f: f32) -> Fit<T> {
    return Fit<T> {
        v: t,
        b: if i > 5 => other(b) else => b,
        i: if i > 5 => next(i) else => i,
        f: if i > 5 => twice(f) else => f,
    }
}

fn <T> matched(t: T, b: bool, i: i32, f: f32) -> Fit<T> {
    return Fit<T> {
        v: t,
        b: match i { case 5 => b default => other(b) },
        i: match i { case 5 => i default => next(i) },
        f: match i { case 5 => f default => twice(f) },
    }
}

fn <T> block(t: T, b: bool, i: i32, f: f32) -> Fit<T> {
    return Fit<T> {
        v: t,
        b: ({ var w = other(b); w }),
        i: ({ var w = next(i); w }),
        f: ({ var w = twice(f); w }),
    }
}

fn main() -> i32 {
    var y: i32 = 3
    println("primary")
    all(1)
    println("specialization")
    all(&y)
    println("fit")
    var p1 = plain(1, true, 2147483647, 0.1)
    var p2 = picked(1, true, 5, 0.1)
    var p3 = picked(1, true, -70000, 0.25)
    var p4 = picked(1, true, 70000, 0.1)
    var p5 = matched(1, true, 70000, 0.1)
    var p6 = block(1, false, 70000, 0.1)
    println(f"plain {p1.b} {p1.i} {p1.f}")
    println(f"arm {p2.b} {p2.i} {p2.f}")
    println(f"arm {p3.b} {p3.i} {p3.f}")
    println(f"arm {p4.b} {p4.i} {p4.f}")
    println(f"case {p5.b} {p5.i} {p5.f}")
    println(f"block {p6.b} {p6.i} {p6.f}")
    var s1 = plain(&y, true, 2147483647, 0.1)
    var s2 = picked(&y, true, 5, 0.1)
    var s3 = picked(&y, true, -70000, 0.25)
    var s4 = picked(&y, true, 70000, 0.1)
    var s5 = matched(&y, true, 70000, 0.1)
    var s6 = block(&y, false, 70000, 0.1)
    println(f"plain {s1.b} {s1.i} {s1.f}")
    println(f"arm {s2.b} {s2.i} {s2.f}")
    println(f"arm {s3.b} {s3.i} {s3.f}")
    println(f"arm {s4.b} {s4.i} {s4.f}")
    println(f"case {s5.b} {s5.i} {s5.f}")
    println(f"block {s6.b} {s6.i} {s6.f}")
    return 0
}

// OUT:      primary
// OUT-NEXT: wider 5
// OUT-NEXT: whole 5
// OUT-NEXT: grow 5
// OUT-NEXT: letter 98
// OUT-NEXT: match 1
// OUT-NEXT: if 1
// OUT-NEXT: third 0.3333333333333333
// OUT-NEXT: pick 0.5
// OUT-NEXT: some 0.5
// OUT-NEXT: half 0.5
// OUT-NEXT: less -2
// OUT-NEXT: minus -8
// OUT-NEXT: flip -1
// OUT-NEXT: times -6
// OUT-NEXT: over -5
// OUT-NEXT: oversum -5
// OUT-NEXT: overone -100
// OUT-NEXT: rest 3
// OUT-NEXT: shift -4
// OUT-NEXT: lone 5
// OUT-NEXT: wrap 200
// OUT-NEXT: specialization
// OUT-NEXT: wider 5
// OUT-NEXT: whole 5
// OUT-NEXT: grow 5
// OUT-NEXT: letter 98
// OUT-NEXT: match 1
// OUT-NEXT: if 1
// OUT-NEXT: third 0.3333333432674408
// OUT-NEXT: pick 0.5
// OUT-NEXT: some 0.5
// OUT-NEXT: half 0.5
// OUT-NEXT: less -2
// OUT-NEXT: minus -8
// OUT-NEXT: flip -1
// OUT-NEXT: times -6
// OUT-NEXT: over -5
// OUT-NEXT: oversum -5
// OUT-NEXT: overone -100
// OUT-NEXT: rest 3
// OUT-NEXT: shift -4
// OUT-NEXT: lone 5
// OUT-NEXT: wrap -56
// OUT-NEXT: fit
// OUT-NEXT: plain true 2147483647 0.10000000149011612
// OUT-NEXT: arm true 5 0.10000000149011612
// OUT-NEXT: arm true -70000 0.25
// OUT-NEXT: arm false 70001 0.20000000298023224
// OUT-NEXT: case false 70001 0.20000000298023224
// OUT-NEXT: block true 70001 0.20000000298023224
// OUT-NEXT: plain true 2147483647 0.1
// OUT-NEXT: arm true 5 0.1
// OUT-NEXT: arm true -70000 0.25
// OUT-NEXT: arm false 70001 0.2
// OUT-NEXT: case false 70001 0.2
// OUT-NEXT: block true 70001 0.2

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
