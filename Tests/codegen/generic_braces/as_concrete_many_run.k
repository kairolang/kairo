// An operator in braces of a generic body on nine choices between constants, which have
// 512 combinations. The field of the specialization has the f64 number of each, as in
// braces on the concrete type: 0.1 + 1 + 2 + 4 + 8 is 15.1.

import std::io::println

struct AloneHalf { var k: f64 }
struct <T> Half { var v: T; var k: f32 }
struct <T> Half<*T> { var v: *T; var k: f64 }

fn many_alone(q: i32) -> AloneHalf {
    return AloneHalf {
        k: 0.1
            + (if q > 0 => 1 else => 0)
            + (if q > 1 => 2 else => 0)
            + (if q > 2 => 4 else => 0)
            + (if q > 3 => 8 else => 0)
            + (if q > 4 => 16 else => 0)
            + (if q > 5 => 32 else => 0)
            + (if q > 6 => 64 else => 0)
            + (if q > 7 => 128 else => 0)
            + (if q > 8 => 256 else => 0),
    }
}

fn <T> many(t: T, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        k: 0.1
            + (if q > 0 => 1 else => 0)
            + (if q > 1 => 2 else => 0)
            + (if q > 2 => 4 else => 0)
            + (if q > 3 => 8 else => 0)
            + (if q > 4 => 16 else => 0)
            + (if q > 5 => 32 else => 0)
            + (if q > 6 => 64 else => 0)
            + (if q > 7 => 128 else => 0)
            + (if q > 8 => 256 else => 0),
    }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"many {many_alone(0).k} {many(&y, 0).k}")
    println(f"many {many_alone(4).k} {many(&y, 4).k}")
    println(f"many {many_alone(9).k} {many(&y, 9).k}")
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
// OUT:      many 0.1 0.1
// OUT-NEXT: many 15.1 15.1
// OUT-NEXT: many 511.1 511.1
