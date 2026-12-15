// kals' clangd bridge: under --emit-headers-layout the body a compile-time
// template keeps in the header joins the line of its declaration, where
// go-to-definition looks for it; the header writes bodies last.

/// Any type's size.
pub eval fn <T> size_of_it() -> usize {
    return sizeof(T)
}

/// A colour.
pub class Box {
    pub var v: i32
    pub fn Box(self) = default
}

/// After.
pub fn after(b: i32) -> i32 { return b }

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h --emit-headers-layout
// RUN: sed -n 5p %t.d/h/emit_headers_layout_eval_fn.hh | %FileCheck %s --check-prefix=L5
// RUN: sed -n 6p %t.d/h/emit_headers_layout_eval_fn.hh | %FileCheck %s --check-prefix=L6
// RUN: sed -n 17p %t.d/h/emit_headers_layout_eval_fn.hh | %FileCheck %s --check-prefix=L17
// RUN: printf '#include "h/emit_headers_layout_eval_fn.hh"\nstatic_assert(emit_headers_layout_eval_fn::size_of_it<char>() == 1);\n' > %t.d/use.cc
// RUN: %clangxx -std=c++23 -fsyntax-only %t.d/use.cc
// L5: /// Any type
// L6: size_of_it() noexcept {
// L17: after(signed int b)
