// An f512 field of a specialization, in braces of a generic body: an operator on a call,
// a call of a generic function and an operator on constants. Each is worked out in the
// type of the specialization's field, as in braces on the concrete type.

import std::io::println

struct Alone { var v: *i32; var k: f512 }
struct <T> Rec { var v: T; var k: f64 }
struct <T> Rec<*T> { var v: *T; var k: f512 }

fn <T> same(t: T) -> T {
    return t
}

fn worked_alone(t: *i32) -> Alone {
    return Alone { v: t, k: 1 + same(0.2) }
}

fn <T> worked(t: T) -> Rec<T> {
    return Rec<T> { v: t, k: 1 + same(0.2) }
}

fn called_alone(t: *i32) -> Alone {
    return Alone { v: t, k: same(0.2) }
}

fn <T> called(t: T) -> Rec<T> {
    return Rec<T> { v: t, k: same(0.2) }
}

fn added_alone(t: *i32, b: bool) -> Alone {
    return Alone { v: t, k: 1 + (if b => 0.2 else => 0.3) }
}

fn <T> added(t: T, b: bool) -> Rec<T> {
    return Rec<T> { v: t, k: 1 + (if b => 0.2 else => 0.3) }
}

fn main() -> i32 {
    var y:         i32 = 3
    var worked_one     = worked_alone(&y)
    var worked_two     = worked(&y)
    println(f"operator {worked_one.k} {worked_two.k}")
    var called_one = called_alone(&y)
    var called_two = called(&y)
    println(f"call {called_one.k} {called_two.k}")
    var added_one = added_alone(&y, true)
    var added_two = added(&y, true)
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
// OUT:      operator 1.2 1.2
// OUT-NEXT: call 0.2 0.2
// OUT-NEXT: constant 1.2 1.2
