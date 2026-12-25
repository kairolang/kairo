// A `const` whose initializer calls a function that runs, as an arm with an operator
// around it, in braces of a generic body: a local one, one worked out from it, one of the
// file and a static member. The value is worked out in the type of the specialization's
// field, as in braces on the concrete type: 1 + 2147483647 is 2147483648 in an i64.

import std::io::println

struct AloneWhole { var k: i64 }
struct <T> Whole { var v: T; var k: i32 }
struct <T> Whole<*T> { var v: *T; var k: i64 }

fn seen(n: i32) -> i32 {
    return n
}

const OUTER: i32 = seen(2147483647)

struct Held {
    static const COUNT: i32 = seen(2147483647)
}

fn own_alone(b: bool) -> AloneWhole {
    const kept = seen(2147483647)
    return AloneWhole { k: 1 + (if b => kept else => 3) }
}

fn <T> own(t: T, b: bool) -> Whole<T> {
    const kept = seen(2147483647)
    return Whole<T> { v: t, k: 1 + (if b => kept else => 3) }
}

fn after_alone(b: bool) -> AloneWhole {
    const kept = seen(2147483646)
    const last = kept + 1
    return AloneWhole { k: 2 + (if b => last else => 3) }
}

fn <T> after(t: T, b: bool) -> Whole<T> {
    const kept = seen(2147483646)
    const last = kept + 1
    return Whole<T> { v: t, k: 2 + (if b => last else => 3) }
}

fn outer_alone(b: bool) -> AloneWhole {
    return AloneWhole { k: 1 + (if b => OUTER else => 3) }
}

fn <T> outer(t: T, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: 1 + (if b => OUTER else => 3) }
}

fn member_alone(b: bool) -> AloneWhole {
    return AloneWhole { k: 1 + (if b => Held::COUNT else => 3) }
}

fn <T> member(t: T, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: 1 + (if b => Held::COUNT else => 3) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"own {own_alone(true).k} {own(&y, true).k}")
    println(f"after {after_alone(true).k} {after(&y, true).k}")
    println(f"outer {outer_alone(true).k} {outer(&y, true).k}")
    println(f"member {member_alone(true).k} {member(&y, true).k}")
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
// OUT:      own 2147483648 2147483648
// OUT-NEXT: after 2147483649 2147483649
// OUT-NEXT: outer 2147483648 2147483648
// OUT-NEXT: member 2147483648 2147483648
