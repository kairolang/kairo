// A method of a generic class has the effects of the body its instance runs.
// An extension may give the method a body of its own for one instance, for
// one argument list or for both, in a file the caller does not import.

import self::inputs::member_specs::bodies
import self::inputs::member_specs::calls
import self::inputs::member_specs::record::*
import std::io::println

fn main() -> i32 {
    var b = Box<u8>()
    calls::plain(&b)
    calls::plain(&b)
    println(f"plain {count()}")
    calls::aliased(&b)
    calls::aliased(&b)
    println(f"aliased {count()}")
    calls::open(&b)
    calls::open(&b)
    println(f"open {count()}")
    calls::every(&b)
    calls::every(&b)
    println(f"every {count()}")
    calls::one(&b)
    calls::one(&b)
    println(f"one {count()}")
    println(f"untouched {calls::untouched(&b)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK:      plain 2
// CHECK-NEXT: aliased 4
// CHECK-NEXT: open 6
// CHECK-NEXT: every 8
// CHECK-NEXT: one 10
// CHECK-NEXT: untouched 1
