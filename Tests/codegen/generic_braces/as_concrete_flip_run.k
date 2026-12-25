// `~` in braces of a generic body on a choice with an arm known only at run time, for a
// field that is a u32 in the first declaration and an i64 in the specialization. The
// i64 is negative, as in braces on the concrete type: `~5` is -6.

import std::io::println

struct AloneFree { var k: i64 }
struct <T> Free { var v: T; var k: u32 }
struct <T> Free<*T> { var v: *T; var k: i64 }

fn flip_alone(n: u32, b: bool) -> AloneFree {
    return AloneFree { k: ~(if b => n else => 3) }
}

fn <T> flip(t: T, n: u32, b: bool) -> Free<T> {
    return Free<T> { v: t, k: ~(if b => n else => 3) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"flip {flip_alone(5, true).k} {flip(&y, 5, true).k}")
    println(f"flip {flip_alone(5, false).k} {flip(&y, 5, false).k}")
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
// OUT:      flip -6 -6
// OUT-NEXT: flip -4 -4
