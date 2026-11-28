// `for *x` and `for const *x` over a mutable C++ range whose elements are
// const bind a pointer to const: the range's own begin() is not const, and
// its `*it` is an lvalue `const int` (a raw `const int*` iterator) or a
// `const int&` (an iterator class).

ffi "c++" import "cxx_const_element_range.h"

fn main() -> i32 {
    var r = ce::ConstInts{}
    var t: i32 = 0
    for *x in r {
        t += *x
    }

    for const *x in r {
        t += *x
    }

    var q = ce::ConstIntsIt{}
    for *x in q {
        t += *x
    }

    for const *x in q {
        t += *x
    }

    return t // 6 + 6 + 30 + 30
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -I %S -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 72
