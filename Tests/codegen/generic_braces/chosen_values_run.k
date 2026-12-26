// A value in braces of a generic body that names what it declares or uses up: the binder
// of a `match` arm and of a `catch`, a choice inside a choice, a list whose elements are
// operators. The field of the specialization has the number of its own type and each
// value is used once, as in braces on the concrete type. A row is the value from those,
// then from the braces in the generic body.

import std::io::println

struct Bad {
    var n: i32
    fn op panic (const self) -> string {
        return "bad"
    }
}

fn risky(q: i32) panic(Bad) -> i32 {
    if q == 9 {
        panic Bad { n: 700 }
    }

    return q
}

fn <T> same(t: T) -> T {
    return t
}

struct AloneWhole { var k: i64 }
struct <T> Whole { var v: T; var k: i32 }
struct <T> Whole<*T> { var v: *T; var k: i64 }
struct AlonePart { var k: f64 }
struct <T> Part { var v: T; var k: f32 }
struct <T> Part<*T> { var v: *T; var k: f64 }
struct AloneList { var k: [f64; 2] }
struct <T> List { var v: T; var k: [i32; 2] }
struct <T> List<*T> { var v: *T; var k: [f64; 2] }

fn bound_alone(n: i32) -> AloneWhole {
    return AloneWhole { k: match n { case 1 => 7 case var x => (x + 2) * 3 } }
}

fn <T> bound(t: T, n: i32) -> Whole<T> {
    return Whole<T> { v: t, k: match n { case 1 => 7 case var x => (x + 2) * 3 } }
}

fn caught_alone(n: i32) -> AloneWhole {
    return AloneWhole { k: 1 + (try risky(n) catch e: Bad => e.n) }
}

fn <T> caught(t: T, n: i32) -> Whole<T> {
    return Whole<T> { v: t, k: 1 + (try risky(n) catch e: Bad => e.n) }
}

fn nested_alone(n: i32, b: bool) -> AlonePart {
    return AlonePart {
        k: (if b => (if n > 3 => same(2.5) * 3 else => same(0.1))
            else => 7 / (if n > 3 => 2 else => 4)),
    }
}

fn <T> nested(t: T, n: i32, b: bool) -> Part<T> {
    return Part<T> {
        v: t,
        k: (if b => (if n > 3 => same(2.5) * 3 else => same(0.1))
            else => 7 / (if n > 3 => 2 else => 4)),
    }
}

fn listed_alone(n: i32, b: bool) -> AloneList {
    return AloneList { k: [n / (if b => 2 else => 3), same(3) / 2] }
}

fn <T> listed(t: T, n: i32, b: bool) -> List<T> {
    return List<T> { v: t, k: [n / (if b => 2 else => 3), same(3) / 2] }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"bound {bound_alone(1).k} {bound(&y, 1).k}")
    println(f"bound {bound_alone(5).k} {bound(&y, 5).k}")
    println(f"caught {caught_alone(9).k} {caught(&y, 9).k}")
    println(f"caught {caught_alone(5).k} {caught(&y, 5).k}")
    println(f"nested {nested_alone(5, true).k} {nested(&y, 5, true).k}")
    println(f"nested {nested_alone(1, true).k} {nested(&y, 1, true).k}")
    println(f"nested {nested_alone(5, false).k} {nested(&y, 5, false).k}")
    println(f"nested {nested_alone(1, false).k} {nested(&y, 1, false).k}")
    println(f"listed {listed_alone(5, true).k[0]} {listed(&y, 5, true).k[0]}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      bound 7 7
// OUT-NEXT: bound 21 21
// OUT-NEXT: caught 701 701
// OUT-NEXT: caught 6 6
// OUT-NEXT: nested 7.5 7.5
// OUT-NEXT: nested 0.1 0.1
// OUT-NEXT: nested 3.5 3.5
// OUT-NEXT: nested 1.75 1.75
// OUT-NEXT: listed 2.5 2.5
