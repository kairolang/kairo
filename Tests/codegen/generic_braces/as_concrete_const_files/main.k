// A constant of another file and one of a C++ header whose value a call gives when the
// program starts, with an operator around it, in braces of a generic body. The value is
// worked out in the type of the specialization's field, as in braces on the concrete
// type: 2147483647 + 1 is 2147483648 in an i64.

ffi "c++" import "held.hh"

import Lb::Held::Held
import std::io::println

struct AloneWhole { var k: i64 }
struct <T> Whole { var v: T; var k: i32 }
struct <T> Whole<*T> { var v: *T; var k: i64 }

fn member_alone(b: bool) -> AloneWhole {
    return AloneWhole { k: Held::COUNT + (if b => 1 else => 3) }
}

fn <T> member(t: T, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: Held::COUNT + (if b => 1 else => 3) }
}

fn header_alone(b: bool) -> AloneWhole {
    return AloneWhole { k: held + (if b => 1 else => 3) }
}

fn <T> header(t: T, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: held + (if b => 1 else => 3) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"member {member_alone(true).k} {member(&y, true).k}")
    println(f"header {header_alone(true).k} {header(&y, true).k}")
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
// OUT:      member 2147483648 2147483648
// OUT-NEXT: header 2147483648 2147483648
