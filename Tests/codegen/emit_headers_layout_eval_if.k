// kals' clangd bridge: under --emit-headers-layout a member inside a
// class's `eval if` keeps its own line, and so do the members after it,
// wherever the header writes the conditional ones.
pub class Sink {
    var n: i32

    pub fn Sink(self) = default

    /// Before.
    pub fn before(self, v: i32) { self.n = v }

    eval if defined!(__CHAR_BIT__) {
        /// Conditional.
        pub fn maybe(self, v: i32) { self.n += v }
    }

    /// After.
    pub fn after(const self) -> i32 { return self.n }
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h --emit-headers-layout
// RUN: sed -n 10p %t.d/h/emit_headers_layout_eval_if.hh | %FileCheck %s --check-prefix=L10
// RUN: sed -n 13p %t.d/h/emit_headers_layout_eval_if.hh | %FileCheck %s --check-prefix=L13
// RUN: sed -n 14p %t.d/h/emit_headers_layout_eval_if.hh | %FileCheck %s --check-prefix=L14
// RUN: sed -n 17p %t.d/h/emit_headers_layout_eval_if.hh | %FileCheck %s --check-prefix=L17
// RUN: sed -n 18p %t.d/h/emit_headers_layout_eval_if.hh | %FileCheck %s --check-prefix=L18
// RUN: printf '#include "h/emit_headers_layout_eval_if.hh"\nint f() { emit_headers_layout_eval_if::Sink s; s.maybe(1); return s.after(); }\n' > %t.d/use.cc
// RUN: %clangxx -std=c++23 -fsyntax-only %t.d/use.cc
// L10: void before(
// L13: /// Conditional.
// L14: void maybe(
// L17: /// After.
// L18: signed int after() const
