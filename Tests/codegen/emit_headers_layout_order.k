// kals' clangd bridge: under --emit-headers-layout a declaration that the
// header writes out of the .k file's order does not push the ones between
// off their lines. An interface's concept is written ahead of the classes
// above it, and a class ahead of the one that holds it by value.

/// Uses what is below it.
pub class First {
    pub var item: Second

    pub fn First(self) = default

    /// Its size.
    pub fn size(const self) -> i32 { return 1 }
}

/// Between the two.
pub fn between(x: i32) -> i32 { return x }

/// Held by value above.
pub class Second {
    pub var a: i32
    pub var b: i32

    pub fn Second(self) = default

    /// Its sum.
    pub fn sum(const self) -> i32 { return self.a + self.b }
}

/// Last in the file.
pub interface Sized {
    fn size(const self) -> i32
}

/// Bounded by it.
pub fn <T impl Sized> twice(a: T) -> i32 { return a.size() * 2 }

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h --emit-headers-layout
// RUN: sed -n 16p %t.d/h/emit_headers_layout_order.hh | %FileCheck %s --check-prefix=L16
// RUN: sed -n 17p %t.d/h/emit_headers_layout_order.hh | %FileCheck %s --check-prefix=L17
// RUN: sed -n 20p %t.d/h/emit_headers_layout_order.hh | %FileCheck %s --check-prefix=L20
// RUN: sed -n 21p %t.d/h/emit_headers_layout_order.hh | %FileCheck %s --check-prefix=L21
// RUN: sed -n 22p %t.d/h/emit_headers_layout_order.hh | %FileCheck %s --check-prefix=L22
// RUN: sed -n 26p %t.d/h/emit_headers_layout_order.hh | %FileCheck %s --check-prefix=L26
// RUN: sed -n 27p %t.d/h/emit_headers_layout_order.hh | %FileCheck %s --check-prefix=L27
// RUN: sed -n 36p %t.d/h/emit_headers_layout_order.hh | %FileCheck %s --check-prefix=L36
// RUN: printf '#include "h/emit_headers_layout_order.hh"\nint f() { emit_headers_layout_order::First a; return emit_headers_layout_order::between(a.item.sum()); }\n' > %t.d/use.cc
// RUN: %clangxx -std=c++23 -fsyntax-only %t.d/use.cc
// L16: /// Between the two.
// L17: between(signed int x)
// L20: class Second {
// L21: signed int a
// L22: signed int b
// L26: /// Its sum.
// L27: signed int sum() const
// L36: twice(
