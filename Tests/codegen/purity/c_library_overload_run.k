// A C library function that takes its arguments by value keeps clang's verdict
// when each argument is a variable of the parameter's own type: C++ prefers no
// other overload to an exact match that is no template. An argument that C++
// spells with another type, as a literal for a `long` is, may pick the overload
// of a header that only another file imports, and the caller has its effects.

ffi "c" import "stdlib.h"

import self::inputs::far_overload::c_library
import std::io::println

fn exact(x: i32) -> i32 {
    return abs(x)
}

fn literal() -> i64 {
    return labs(3)
}

fn same_width(x: i64) -> i64 {
    return llabs(x)
}

fn main() -> i32 {
    var a = exact(-4) + exact(-4)
    println(f"exact {c_library::taken()} {a}")
    literal()
    literal()
    println(f"literal {c_library::taken()}")
    same_width(5)
    same_width(5)
    println(f"same width {c_library::taken()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, host-linux
// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=MARK
// MARK: __attribute{{(__)?}}((const)) signed int exact(
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK:      exact 0 8
// CHECK-NEXT: literal 2
// CHECK-NEXT: same width 2
