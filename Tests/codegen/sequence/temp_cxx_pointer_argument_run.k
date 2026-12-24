// A temporary passed through a C++ function pointer whose parameter is a
// `const T&` or a `T&&` lives to the end of the statement, as one passed to
// the function by name does: what the call returns can point into it.

ffi "c++" import "temp_cxx_pointer_argument.h"

import std::io::println

fn n(x: i32) -> i32 {
    return x
}

fn main() -> i32 {
    var t = table()
    println(f"by name {read(look(Held(1)), n(2))} {read(take(Held(2)), n(2))}")
    println(f"const T& {read(t.look(Held(3)), n(2))}")
    println(f"T&& {read(t.take(Held(4)), n(2))}")
    println(f"returned {read(getter()(Held(5)), n(2))}")

    var x = read(t.look(Held(6)), n(2)) / n(1)
    println(f"divided {x}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      by name 1 2
// CHECK-NEXT: const T& 3
// CHECK-NEXT: T&& 4
// CHECK-NEXT: returned 5
// CHECK-NEXT: divided 6
