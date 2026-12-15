// kals' clangd bridge: under --emit-headers-layout a prototype stays below
// the class whose nested name it spells, also when the class is an instance
// of a template: `Gen<int>::Inner` needs the template defined.

pub fn plain(a: Outer::Inner) -> i32 { return 1 }

pub fn instance(a: Gen<i32>::Inner) -> i32 { return 1 }

pub class <T> Gen {
    pub class Inner {
        pub var v: i32
        pub fn Inner(self) = default
    }

    pub var t: T
    pub fn Gen(self) = default
}

pub class Outer {
    pub class Inner {
        pub var v: i32
        pub fn Inner(self) = default
    }

    pub var t: i32
    pub fn Outer(self) = default
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h --emit-headers-layout
// RUN: printf '#include "h/emit_headers_layout_nested_name.hh"\nint f() { return emit_headers_layout_nested_name::instance({}) + emit_headers_layout_nested_name::plain({}); }\n' > %t.d/use.cc
// RUN: { %clangxx -std=c++23 -fsyntax-only -I %S/../../Lib %t.d/use.cc 2>&1 || true; } | %FileCheck %s --check-prefix=CXX --allow-empty
// CXX-NOT: error
