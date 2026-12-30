// An operator in braces of a generic body with an operand known only at run time: under a
// minus sign, the result of a call, the number a shift reads, an unsigned number, an
// element of a list and a nullable. Each is worked out in the type of the
// specialization's field, as in braces on the concrete type: 1 - 2 is -1 in an i64 and
// -(-2147483648) is 2147483648.

import std::io::println

struct AloneWhole { var k: i64 }
struct <T> Whole { var v: T; var k: i32 }
struct <T> Whole<*T> { var v: *T; var k: i64 }
struct AloneFree { var k: i64 }
struct <T> Free { var v: T; var k: u32 }
struct <T> Free<*T> { var v: *T; var k: i64 }
struct AloneFrees { var k: [i64; 2] }
struct <T> Frees { var v: T; var k: [u32; 2] }
struct <T> Frees<*T> { var v: *T; var k: [i64; 2] }
struct AloneMaybe { var k: f64? }
struct <T> Maybe { var v: T; var k: i32? }
struct <T> Maybe<*T> { var v: *T; var k: f64? }

fn same(n: i32) -> i32 {
    return n
}

fn negated_alone(n: i32, b: bool) -> AloneWhole {
    return AloneWhole { k: -(if b => n else => 2) }
}

fn <T> negated(t: T, n: i32, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: -(if b => n else => 2) }
}

fn called_alone(n: i32, b: bool) -> AloneWhole {
    return AloneWhole { k: same(n) - (if b => 1 else => 2) }
}

fn <T> called(t: T, n: i32, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: same(n) - (if b => 1 else => 2) }
}

fn right_alone(n: i32) -> AloneWhole {
    return AloneWhole { k: 2147483647 * 2 >> n }
}

fn <T> right(t: T, n: i32) -> Whole<T> {
    return Whole<T> { v: t, k: 2147483647 * 2 >> n }
}

fn free_alone(n: u32, b: bool) -> AloneFree {
    return AloneFree { k: n - (if b => 2 else => 3) }
}

fn <T> free(t: T, n: u32, b: bool) -> Free<T> {
    return Free<T> { v: t, k: n - (if b => 2 else => 3) }
}

fn frees_alone(n: u32, b: bool) -> AloneFrees {
    return AloneFrees { k: [~(if b => n else => 3), 1] }
}

fn <T> frees(t: T, n: u32, b: bool) -> Frees<T> {
    return Frees<T> { v: t, k: [~(if b => n else => 3), 1] }
}

fn maybe_alone(n: i32, b: bool) -> AloneMaybe {
    return AloneMaybe { k: n / (if b => 2 else => 4) }
}

fn <T> maybe(t: T, n: i32, b: bool) -> Maybe<T> {
    return Maybe<T> { v: t, k: n / (if b => 2 else => 4) }
}

fn main() -> i32 {
    var y:     i32 = 3
    var least: i32 = -2147483648
    println(
        f"negated {negated_alone(least, true).k} {negated(&y, least, true).k}",
    )

    println(f"called {called_alone(least, true).k} {called(&y, least, true).k}")
    println(f"right {right_alone(1).k} {right(&y, 1).k}")
    println(f"free {free_alone(1, true).k} {free(&y, 1, true).k}")
    println(f"frees {frees_alone(5, true).k[0]} {frees(&y, 5, true).k[0]}")
    println(f"maybe {maybe_alone(5, true).k ?? 0} {maybe(&y, 5, true).k ?? 0}")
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
// OUT:      negated 2147483648 2147483648
// OUT-NEXT: called -2147483649 -2147483649
// OUT-NEXT: right 2147483647 2147483647
// OUT-NEXT: free -1 -1
// OUT-NEXT: frees -6 -6
// OUT-NEXT: maybe 2.5 2.5
