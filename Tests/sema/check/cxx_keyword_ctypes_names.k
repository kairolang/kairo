import std::ctypes

type long = i64

fn f(x: ctypes::long, y: ctypes::int, z: ctypes::double) -> ctypes::short {
    return 0
}

fn main() -> i32 {
    return 0
}

// std::ctypes declares `long`, `int`, `short`, `float` and `double` under
// their C names: the library may, since every use of one is spelled as that
// C type. A user file's alias of the same name is still SC004E, and the
// uses of the library's names are not.
//
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: cxx_keyword_ctypes_names.k:3:6: error [SC004E]: type alias name 'long' is a C++ keyword; C++ sees a Kairo name as written, so it cannot declare or name this one
// CHECK-NOT: error
