// kals' clangd bridge: a template over a class-typed value parameter is
// declared after that class, so under --emit-headers-layout its forward
// declaration stays in the header, below the class, while the others go to
// the prelude. What names the template stays below it too.

/// Names the template above it.
pub fn area_of(w: *Widget<Pt(2, 3)>) -> i32 { return w->area() }

pub struct Holder {
    pub var w: *Widget<Pt(2, 3)>
    pub var n: i32
}

pub struct Pt {
    pub var x: i32
    pub var y: i32
    pub eval fn Pt(self, x: i32, y: i32) {
        self.x = x
        self.y = y
    }
}

/// A widget.
pub class <eval P: Pt> Widget {
    pub fn area(const self) -> i32 { return P.x * P.y }
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h --emit-headers-layout
// RUN: sed -n 24p %t.d/h/emit_headers_layout_value_param.hh | %FileCheck %s --check-prefix=L24
// RUN: printf '#include "h/emit_headers_layout_value_param.hh"\nint f(emit_headers_layout_value_param::Holder& h) { return emit_headers_layout_value_param::area_of(h.w); }\n' > %t.d/use.cc
// RUN: { %clangxx -std=c++23 -fsyntax-only -I %S/../../Lib %t.d/use.cc 2>&1 || true; } | %FileCheck %s --check-prefix=CXX --allow-empty
// L24: class Widget {
// CXX-NOT: error
