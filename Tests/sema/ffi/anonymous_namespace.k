// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 42
//
// A C++ unnamed namespace adds no name of its own: its members are names of
// the enclosing namespace. `namespace { struct A; }` is `A` at the top level,
// the same inside `lib` is `lib::B`, and one inside the inline namespace
// `lib::v1` is both `lib::v1::C` and `lib::C`.
// anonymous_namespace_errors.k: a member is not visible outside its
// enclosing namespace.

ffi "c++" import "anonymous_namespace.h"

fn main() -> i32 {
    var x: A
    x.a = 1
    var y: lib::B
    y.b = 2
    var z: lib::v1::C
    z.c = 3
    var w: lib::C
    w.c = 4
    // 1 + 2 + 3 + 4 + 3 + 7 + 4 + 9 = 33, + 9 = 42
    return x.a + y.b + z.c + w.c + fa() + CA + lib::fb() + lib::CB + 9
}

// DIAG-NOT: error
