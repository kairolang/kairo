// `std::c_char` reaches the std root through its `pub import ctypes::*`:
// it names a type as a parameter, a local, a generic argument and a cast
// target, as `import std::c_char` and an expression path already allow.

// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --allow-empty
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 65

// CHECK-NOT: error

import std

fn code(c: std::c_char) -> i32 {
    return c as i32
}

fn <T> id(x: T) -> T {
    return x
}

fn main() -> i32 {
    var x:  std::c_char   = 65
    var xs: [std::c_char] = [x]
    var y                 = id<std::c_char>(65 as std::c_char)
    if code(xs[0]) != code(y) {
        return 1
    }

    return code(x)
}
