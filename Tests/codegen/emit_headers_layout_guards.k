// kals' clangd bridge: under --emit-headers-layout the include guards of
// the conformances between small extend blocks take lines no declaration
// wants, so the blocks' functions keep theirs.
pub interface Named {
    fn tag(const self) -> i32
}

pub class A {
    pub var x: i32
    pub fn A(self) = default
}

pub class B {
    pub var x: i32
    pub fn B(self) = default
}

extend A impl Named {
    /// The tag of A.
    pub fn tag(const self) -> i32 { return 1 }
}

extend B impl Named {
    /// The tag of B.
    pub fn tag(const self) -> i32 { return 2 }
}

extend i32 impl Named {
    /// The tag of i32.
    pub fn tag(const self) -> i32 { return 3 }
}

/// After the blocks.
pub fn after(x: i32) -> i32 { return x }

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h --emit-headers-layout
// RUN: sed -n 13p %t.d/h/emit_headers_layout_guards.hh | %FileCheck %s --check-prefix=L13
// RUN: sed -n 20p %t.d/h/emit_headers_layout_guards.hh | %FileCheck %s --check-prefix=L20
// RUN: sed -n 25p %t.d/h/emit_headers_layout_guards.hh | %FileCheck %s --check-prefix=L25
// RUN: sed -n 30p %t.d/h/emit_headers_layout_guards.hh | %FileCheck %s --check-prefix=L30
// RUN: sed -n 33p %t.d/h/emit_headers_layout_guards.hh | %FileCheck %s --check-prefix=L33
// RUN: sed -n 34p %t.d/h/emit_headers_layout_guards.hh | %FileCheck %s --check-prefix=L34
// RUN: printf '#include "h/emit_headers_layout_guards.hh"\nint f() { return emit_headers_layout_guards::after(1); }\n' > %t.d/use.cc
// RUN: %clangxx -std=c++23 -fsyntax-only %t.d/use.cc
// L13: class B {
// L20: signed int tag(const{{ ?}}::emit_headers_layout_guards::A* self)
// L25: signed int tag(const{{ ?}}::emit_headers_layout_guards::B* self)
// L30: signed int tag(const signed int* self)
// L33: /// After the blocks.
// L34: after(signed int x)
