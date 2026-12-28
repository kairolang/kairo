// A generic function given only untyped numbers runs in the type the field has in the
// instance. What it divides or shifts right there differs from what it gives in another
// type, so a narrower field and a wider one of a specialization have a number of their
// own, as in braces on the concrete type. A row is the value from those, then from the
// braces in the generic body.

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
struct AloneMore { var k: i64 }
struct <T> More { var v: T; var k: i32 }
struct <T> More<*T> { var v: *T; var k: i64 }
struct AloneMoreReal { var k: f64 }
struct <T> MoreReal { var v: T; var k: f32 }
struct <T> MoreReal<*T> { var v: *T; var k: f64 }

fn less_same_alone() -> AloneLess {
    return AloneLess { k: same(3) }
}

fn <T> less_same(t: T) -> Less<T> {
    return Less<T> { v: t, k: same(3) }
}

fn less_part_alone() -> AloneLess {
    return AloneLess { k: part(100000, 10) }
}

fn <T> less_part(t: T) -> Less<T> {
    return Less<T> { v: t, k: part(100000, 10) }
}

fn less_down_alone() -> AloneLess {
    return AloneLess { k: down(2000000000, 4) }
}

fn <T> less_down(t: T) -> Less<T> {
    return Less<T> { v: t, k: down(2000000000, 4) }
}

fn less_added_alone() -> AloneLess {
    return AloneLess { k: 1 + part(100000, 10) }
}

fn <T> less_added(t: T) -> Less<T> {
    return Less<T> { v: t, k: 1 + part(100000, 10) }
}

fn less_real_alone() -> AloneLessReal {
    return AloneLessReal { k: part(0.1, 3.0) }
}

fn <T> less_real(t: T) -> LessReal<T> {
    return LessReal<T> { v: t, k: part(0.1, 3.0) }
}

fn more_same_alone() -> AloneMore {
    return AloneMore { k: same(3) }
}

fn <T> more_same(t: T) -> More<T> {
    return More<T> { v: t, k: same(3) }
}

fn more_part_alone() -> AloneMore {
    return AloneMore { k: part(100000, 10) }
}

fn <T> more_part(t: T) -> More<T> {
    return More<T> { v: t, k: part(100000, 10) }
}

fn more_down_alone() -> AloneMore {
    return AloneMore { k: down(2000000000, 4) }
}

fn <T> more_down(t: T) -> More<T> {
    return More<T> { v: t, k: down(2000000000, 4) }
}

fn more_added_alone() -> AloneMore {
    return AloneMore { k: 1 + part(100000, 10) }
}

fn <T> more_added(t: T) -> More<T> {
    return More<T> { v: t, k: 1 + part(100000, 10) }
}

fn more_real_alone() -> AloneMoreReal {
    return AloneMoreReal { k: part(0.1, 3.0) }
}

fn <T> more_real(t: T) -> MoreReal<T> {
    return MoreReal<T> { v: t, k: part(0.1, 3.0) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"less_same {less_same_alone().k} {less_same(&y).k}")
    println(f"less_part {less_part_alone().k} {less_part(&y).k}")
    println(f"less_down {less_down_alone().k} {less_down(&y).k}")
    println(f"less_added {less_added_alone().k} {less_added(&y).k}")
    println(f"less_real {less_real_alone().k} {less_real(&y).k}")
    println(f"more_same {more_same_alone().k} {more_same(&y).k}")
    println(f"more_part {more_part_alone().k} {more_part(&y).k}")
    println(f"more_down {more_down_alone().k} {more_down(&y).k}")
    println(f"more_added {more_added_alone().k} {more_added(&y).k}")
    println(f"more_real {more_real_alone().k} {more_real(&y).k}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      less_same 3 3
// OUT-NEXT: less_part 141006540 141006540
// OUT-NEXT: less_down -18435456 -18435456
// OUT-NEXT: less_added 141006541 141006541
// OUT-NEXT: less_real 0.0033333336 0.0033333336
// OUT-NEXT: more_same 3 3
// OUT-NEXT: more_part 1000000000 1000000000
// OUT-NEXT: more_down 250000000 250000000
// OUT-NEXT: more_added 1000000001 1000000001
// OUT-NEXT: more_real 0.003333333333333334 0.003333333333333334
