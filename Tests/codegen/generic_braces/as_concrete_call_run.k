// A generic function called with untyped numbers alone in braces of a generic body
// gives a number of the type the field has in the instance, as in braces on the
// concrete type: `id(0.2)` for an f64 field is 0.2, and `t * t / d` of 100000 and 10
// for an i64 field is 1000000000.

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

struct AloneHalf { var k: f64 }
struct <T> Half { var v: T; var k: f32 }
struct <T> Half<*T> { var v: *T; var k: f64 }
struct AloneWhole { var k: i64 }
struct <T> Whole { var v: T; var k: i32 }
struct <T> Whole<*T> { var v: *T; var k: i64 }

fn lone_alone() -> AloneHalf {
    return AloneHalf { k: same(0.2) }
}

fn <T> lone(t: T) -> Half<T> {
    return Half<T> { v: t, k: same(0.2) }
}

fn added_alone() -> AloneHalf {
    return AloneHalf { k: 1 + same(0.2) }
}

fn <T> added(t: T) -> Half<T> {
    return Half<T> { v: t, k: 1 + same(0.2) }
}

fn picked_alone(b: bool) -> AloneHalf {
    return AloneHalf { k: if b => same(0.1) else => 0.5 }
}

fn <T> picked(t: T, b: bool) -> Half<T> {
    return Half<T> { v: t, k: if b => same(0.1) else => 0.5 }
}

fn divided_alone() -> AloneHalf {
    return AloneHalf { k: part(0.1, 3.0) }
}

fn <T> divided(t: T) -> Half<T> {
    return Half<T> { v: t, k: part(0.1, 3.0) }
}

fn whole_alone() -> AloneWhole {
    return AloneWhole { k: same(3) }
}

fn <T> whole(t: T) -> Whole<T> {
    return Whole<T> { v: t, k: same(3) }
}

fn squared_alone() -> AloneWhole {
    return AloneWhole { k: part(100000, 10) }
}

fn <T> squared(t: T) -> Whole<T> {
    return Whole<T> { v: t, k: part(100000, 10) }
}

fn beside_alone() -> AloneWhole {
    return AloneWhole { k: 1 + part(100000, 10) }
}

fn <T> beside(t: T) -> Whole<T> {
    return Whole<T> { v: t, k: 1 + part(100000, 10) }
}

fn doubled_alone() -> AloneWhole {
    return AloneWhole { k: down(2000000000, 4) }
}

fn <T> doubled(t: T) -> Whole<T> {
    return Whole<T> { v: t, k: down(2000000000, 4) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"lone {lone_alone().k} {lone(&y).k}")
    println(f"added {added_alone().k} {added(&y).k}")
    println(f"picked {picked_alone(true).k} {picked(&y, true).k}")
    println(f"picked {picked_alone(false).k} {picked(&y, false).k}")
    println(f"divided {divided_alone().k} {divided(&y).k}")
    println(f"whole {whole_alone().k} {whole(&y).k}")
    println(f"squared {squared_alone().k} {squared(&y).k}")
    println(f"beside {beside_alone().k} {beside(&y).k}")
    println(f"doubled {doubled_alone().k} {doubled(&y).k}")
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
// OUT:      lone 0.2 0.2
// OUT-NEXT: added 1.2 1.2
// OUT-NEXT: picked 0.1 0.1
// OUT-NEXT: picked 0.5 0.5
// OUT-NEXT: divided 0.003333333333333334 0.003333333333333334
// OUT-NEXT: whole 3 3
// OUT-NEXT: squared 1000000000 1000000000
// OUT-NEXT: beside 1000000001 1000000001
// OUT-NEXT: doubled 250000000 250000000
