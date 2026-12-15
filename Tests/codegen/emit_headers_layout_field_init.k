// kals' clangd bridge: under --emit-headers-layout a field keeps its place
// among the fields wherever its line is. One whose default runs code is
// written `T x = f();`, which reads like a member function, and those move.
pub fn seven() -> i32 { return 7 }

pub class C {
    /// One.
    pub fn one(self) { }

    pub var a: i32 = seven()

    /// Two.
    pub fn two(self) { }

    pub var b: i64

    /// Three.
    pub fn three(self) { }

    pub fn C(self) { self.b = 1 }
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h --emit-headers-layout
// RUN: sed -n 8p %t.d/h/emit_headers_layout_field_init.hh | %FileCheck %s --check-prefix=L8
// RUN: sed -n 13p %t.d/h/emit_headers_layout_field_init.hh | %FileCheck %s --check-prefix=L13
// RUN: printf '#include "h/emit_headers_layout_field_init.hh"\nusing C = emit_headers_layout_field_init::C;\nstatic_assert(__builtin_offsetof(C, a) == 0 && __builtin_offsetof(C, b) == 8);\n' > %t.d/use.cc
// RUN: %clangxx -std=c++23 -fsyntax-only %t.d/use.cc
// L8: void one(
// L13: void two(
