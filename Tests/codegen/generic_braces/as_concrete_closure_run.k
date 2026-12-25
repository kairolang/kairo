// A closure in the value of a field, in braces of a generic body: in a run-time operator,
// around calls of a generic function and in an operator on constants. Each is worked out
// in the type of the specialization's field, as in braces on the concrete type.

import std::io::println

struct Alone { var v: *i32; var k: f64 }
struct <T> Rec { var v: T; var k: f32 }
struct <T> Rec<*T> { var v: *T; var k: f64 }
struct AloneWhole { var v: *i32; var k: i64 }
struct <T> Whole { var v: T; var k: i32 }
struct <T> Whole<*T> { var v: *T; var k: i64 }

fn <T> same(t: T) -> T {
    return t
}

fn holds(f: fn (i32) -> bool) -> bool {
    return f(3)
}

fn worked_alone(t: *i32, n: i32) -> AloneWhole {
    return AloneWhole {
        v: t,
        k: n + (if holds(fn (a: i32) -> bool { return a > 1 }) => 2 else => 3),
    }
}

fn <T> worked(t: T, n: i32) -> Whole<T> {
    return Whole<T> { v: t, k: n + (if holds(fn (a: i32) -> bool { return a > 1 }) => 2 else => 3) }
}

fn called_alone(t: *i32) -> Alone {
    return Alone {
        v: t,
        k: (if holds(fn (a: i32) -> bool { return a > 1 }) => same(0.2) else => same(0.3)),
    }
}

fn <T> called(t: T) -> Rec<T> {
    return Rec<T> {
        v: t,
        k: (if holds(fn (a: i32) -> bool { return a > 1 }) => same(0.2) else => same(0.3)),
    }
}

fn added_alone(t: *i32) -> Alone {
    return Alone {
        v: t,
        k: 1 + (if holds(fn (a: i32) -> bool { return a > 1 }) => 0.2 else => 0.3),
    }
}

fn <T> added(t: T) -> Rec<T> {
    return Rec<T> {
        v: t,
        k: 1 + (if holds(fn (a: i32) -> bool { return a > 1 }) => 0.2 else => 0.3),
    }
}

fn main() -> i32 {
    var y:         i32 = 3
    var worked_one     = worked_alone(&y, 2147483647)
    var worked_two     = worked(&y, 2147483647)
    println(f"operator {worked_one.k} {worked_two.k}")
    var called_one = called_alone(&y)
    var called_two = called(&y)
    println(f"call {called_one.k} {called_two.k}")
    var added_one = added_alone(&y)
    var added_two = added(&y)
    println(f"constant {added_one.k} {added_two.k}")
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
// OUT:      operator 2147483649 2147483649
// OUT-NEXT: call 0.2 0.2
// OUT-NEXT: constant 1.2 1.2
