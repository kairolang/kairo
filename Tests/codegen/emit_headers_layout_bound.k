// kals' clangd bridge: under --emit-headers-layout a function moved up to
// its line stays below the concept its bound names, and outside the include
// guard of a witness: the header compiles, and the function is declared.
pub fn <T impl Scalable> thrice(a: T) -> i32 {
    return a.scale(3)
}

pub interface Scalable {
    fn scale(const self, factor: i32) -> i32
}

pub class Base {
    pub var base: i32 = 3
    fn Base(self) { }
    pub fn scale(const self, factor: i32) -> i32 = self.base * factor
}

pub fn <T impl Scalable> twice(a: T) -> i32 {
    return a.scale(2)
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h --emit-headers-layout
// RUN: sed -n 18p %t.d/h/emit_headers_layout_bound.hh | %FileCheck %s --check-prefix=L18
// RUN: printf '#include "h/emit_headers_layout_bound.hh"\nint f(emit_headers_layout_bound::Base& b) { return emit_headers_layout_bound::twice(b) + emit_headers_layout_bound::thrice(b); }\n' > %t.d/use.cc
// RUN: %clangxx -std=c++23 -fsyntax-only %t.d/use.cc
// L18: requires({{ ?}}::emit_headers_layout_bound::Scalable_c<T>) signed int twice(
