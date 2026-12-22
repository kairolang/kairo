// A Kairo generic function named as a C++ function pointer argument is the
// instance the pointer parameter deduces, or the one C++ deduces where the
// pointer's type is itself a template parameter ([temp.deduct.funcaddr]).

ffi "c++" import "generic_fn_to_c_pointer.h"

fn <T> keep(x: T) -> T {
    return x
}

fn <T> peek(x: T) { }

fn main() -> i32 {
    visit(peek, 1)
    return guard(keep, 1) + twice(keep, 3) - 4
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
