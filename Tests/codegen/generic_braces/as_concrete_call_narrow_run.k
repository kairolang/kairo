// A generic function called with untyped numbers alone in braces of a generic body, for
// a field that is narrower in the specialization, runs in the type of that field, as in
// braces on the concrete type: `t * t / d` of 100000 and 10 wraps in an i32 and is
// 141006540.

import std::io::println

interface Div {
    fn op / (const self, const o: Self) -> Self
    fn op * (const self, const o: Self) -> Self
}

interface Shr {
    fn op >> (const self, const o: Self) -> Self
    fn op + (const self, const o: Self) -> Self
}

fn <T> same(t: T) -> T {
    return t
}

fn <T impl Div> part(t: T, d: T) -> T {
    return t * t / d
}

fn <T impl Shr> down(t: T, n: T) -> T {
    return (t + t) >> n
}

struct AloneLess { var k: i32 }
struct <T> Less { var v: T; var k: i64 }
struct <T> Less<*T> { var v: *T; var k: i32 }
struct AloneLessReal { var k: f32 }
struct <T> LessReal { var v: T; var k: f64 }
struct <T> LessReal<*T> { var v: *T; var k: f32 }

fn whole_alone() -> AloneLess {
    return AloneLess { k: same(3) }
}

fn <T> whole(t: T) -> Less<T> {
    return Less<T> { v: t, k: same(3) }
}

fn squared_alone() -> AloneLess {
    return AloneLess { k: part(100000, 10) }
}

fn <T> squared(t: T) -> Less<T> {
    return Less<T> { v: t, k: part(100000, 10) }
}

fn beside_alone() -> AloneLess {
    return AloneLess { k: 1 + part(100000, 10) }
}

fn <T> beside(t: T) -> Less<T> {
    return Less<T> { v: t, k: 1 + part(100000, 10) }
}

fn doubled_alone() -> AloneLess {
    return AloneLess { k: down(2000000000, 4) }
}

fn <T> doubled(t: T) -> Less<T> {
    return Less<T> { v: t, k: down(2000000000, 4) }
}

fn divided_alone() -> AloneLessReal {
    return AloneLessReal { k: part(0.1, 3.0) }
}

fn <T> divided(t: T) -> LessReal<T> {
    return LessReal<T> { v: t, k: part(0.1, 3.0) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"whole {whole_alone().k} {whole(&y).k}")
    println(f"squared {squared_alone().k} {squared(&y).k}")
    println(f"beside {beside_alone().k} {beside(&y).k}")
    println(f"doubled {doubled_alone().k} {doubled(&y).k}")
    println(f"divided {divided_alone().k} {divided(&y).k}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// XFAIL: *
// Waits on braces of a generic body that work a number out in the type the field has
// in the instance, and not in the type of the first declaration's field.
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      whole 3 3
// OUT-NEXT: squared 141006540 141006540
// OUT-NEXT: beside 141006541 141006541
// OUT-NEXT: doubled -18435456 -18435456
// OUT-NEXT: divided 0.0033333336 0.0033333336
