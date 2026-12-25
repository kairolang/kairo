// An array field of generic braces that stands behind another field, whose value
// has the type of the parameter: each number of the list is worked out in the type
// of the elements that take it, for integers and fractions, in a list of lists,
// and beside a value known only at run time. A row is the values from the braces
// on the concrete type, then from the generic body, for the first declaration and
// for the specialization.

import std::io::println

struct <T> Second { var v: T; var j: [f32; 2] }
struct <T> Second<*T> { var v: *T; var j: [f64; 2] }
struct SecondOne { var j: [f32; 2] }
struct SecondTwo { var j: [f64; 2] }

fn <T> second(t: T) -> Second<T> {
    return Second<T> { v: t, j: [0.1, 0.2] }
}

struct <T> Third { var v: T; var n: i32; var j: [i32; 3] }
struct <T> Third<*T> { var v: *T; var n: i32; var j: [i64; 3] }
struct ThirdOne { var n: i32; var j: [i32; 3] }
struct ThirdTwo { var n: i32; var j: [i64; 3] }

fn <T> third(t: T) -> Third<T> {
    return Third<T> { v: t, n: 7 / 2, j: [2147483647 + 1, 7 / 2, -3] }
}

struct <T> Behind { var k: [T; 2]; var j: [i64; 2] }
struct <T> Behind<*T> { var k: [*T; 2]; var j: [i32; 2] }
struct BehindOne { var j: [i64; 2] }
struct BehindTwo { var j: [i32; 2] }

fn <T> behind(t: T, u: T) -> Behind<T> {
    return Behind<T> { k: [t, u], j: [1 << 20, -7 / 2] }
}

struct <T> Nested { var v: T; var j: [[f32; 2]; 2] }
struct <T> Nested<*T> { var v: *T; var j: [[f64; 2]; 2] }
struct NestedOne { var j: [[f32; 2]; 2] }
struct NestedTwo { var j: [[f64; 2]; 2] }

fn <T> nested(t: T) -> Nested<T> {
    return Nested<T> { v: t, j: [[0.1, 0.1 * 3], [1 / 3, 7 / 2.0]] }
}

struct <T> Beside { var v: T; var j: [f32; 3] }
struct <T> Beside<*T> { var v: *T; var j: [f64; 3] }
struct BesideOne { var j: [f32; 3] }
struct BesideTwo { var j: [f64; 3] }

fn <T> beside(t: T, q: i32, f: f32) -> Beside<T> {
    return Beside<T> { v: t, j: [0.1, f, if q == 1 => 0.2 else => 0.3] }
}

fn main() -> i32 {
    var y: i32 = 3
    {
        var p = SecondOne { j: [0.1, 0.2] }
        var q = SecondTwo { j: [0.1, 0.2] }
        var a = second(5)
        var b = second(&y)
        println(f"second {p.j[0]} {p.j[1]} | {a.j[0]} {a.j[1]}")
        println(f"second {q.j[0]} {q.j[1]} | {b.j[0]} {b.j[1]}")
    }

    {
        var p = ThirdOne { n: 7 / 2, j: [2147483647 + 1, 7 / 2, -3] }
        var q = ThirdTwo { n: 7 / 2, j: [2147483647 + 1, 7 / 2, -3] }
        var a = third(5)
        var b = third(&y)
        println(
            f"third {p.n} {p.j[0]} {p.j[1]} {p.j[2]} | {a.n} {a.j[0]} {a.j[1]} {a.j[2]}",
        )

        println(
            f"third {q.n} {q.j[0]} {q.j[1]} {q.j[2]} | {b.n} {b.j[0]} {b.j[1]} {b.j[2]}",
        )
    }

    {
        var p = BehindOne { j: [1 << 20, -7 / 2] }
        var q = BehindTwo { j: [1 << 20, -7 / 2] }
        var a = behind(5, 6)
        var b = behind(&y, &y)
        println(f"behind {p.j[0]} {p.j[1]} | {a.j[0]} {a.j[1]}")
        println(f"behind {q.j[0]} {q.j[1]} | {b.j[0]} {b.j[1]}")
    }

    {
        var p = NestedOne { j: [[0.1, 0.1 * 3], [1 / 3, 7 / 2.0]] }
        var q = NestedTwo { j: [[0.1, 0.1 * 3], [1 / 3, 7 / 2.0]] }
        var a = nested(5)
        var b = nested(&y)
        println(
            f"nested {p.j[0][0]} {p.j[0][1]} {p.j[1][0]} {p.j[1][1]} | {a.j[0][0]} {a.j[0][1]} {a.j[1][0]} {a.j[1][1]}",
        )

        println(
            f"nested {q.j[0][0]} {q.j[0][1]} {q.j[1][0]} {q.j[1][1]} | {b.j[0][0]} {b.j[0][1]} {b.j[1][0]} {b.j[1][1]}",
        )
    }

    {
        var f: f32 = 2.5
        var c      = y - 2
        var p      = BesideOne { j: [0.1, f, if c == 1 => 0.2 else => 0.3] }
        var q      = BesideTwo { j: [0.1, f, if c == 1 => 0.2 else => 0.3] }
        var a      = beside(5, c, f)
        var b      = beside(&y, c, f)
        println(
            f"beside {p.j[0]} {p.j[1]} {p.j[2]} | {a.j[0]} {a.j[1]} {a.j[2]}",
        )

        println(
            f"beside {q.j[0]} {q.j[1]} {q.j[2]} | {b.j[0]} {b.j[1]} {b.j[2]}",
        )
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      second 0.1 0.2 | 0.1 0.2
// OUT-NEXT: second 0.1 0.2 | 0.1 0.2
// OUT-NEXT: third 3 -2147483648 3 -3 | 3 -2147483648 3 -3
// OUT-NEXT: third 3 2147483648 3 -3 | 3 2147483648 3 -3
// OUT-NEXT: behind 1048576 -3 | 1048576 -3
// OUT-NEXT: behind 1048576 -3 | 1048576 -3
// OUT-NEXT: nested 0.1 0.3 0.33333334 3.5 | 0.1 0.3 0.33333334 3.5
// OUT-NEXT: nested 0.1 0.30000000000000004 0.3333333333333333 3.5 | 0.1 0.30000000000000004 0.3333333333333333 3.5
// OUT-NEXT: beside 0.1 2.5 0.2 | 0.1 2.5 0.2
// OUT-NEXT: beside 0.1 2.5 0.2 | 0.1 2.5 0.2
