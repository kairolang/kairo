// An `if` expression of a narrow integer type (u16) as an argument to an
// imported C++ overload set. Every arm an lvalue of u16: the conditional is an
// lvalue and binds `const unsigned short&`, so it must not be wrapped in a
// cast to the join type. A literal arm makes a new value, which binds `&&`.
// Sema records the overload C++ takes in each case, so the pass stays silent.

ffi "c++" import "if_lvalue_arms_narrow.h"

fn main() -> i32 {
    var s: NarrowSink
    var c             = true
    var a: u16        = 7
    var b: u16        = 9
    s.num(if (c) => (a) else => b) // lvalues: const unsigned short&
    var r = s.last
    s.num(if (c) => (a) else => 4) // a literal arm: unsigned short&&
    r = r * 10 + s.last
    if r != 12 {
        return 1
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -fsema-agreement -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --allow-empty
// CHECK-NOT: I012W
// CHECK-NOT: error
// RUN: %t.exe
