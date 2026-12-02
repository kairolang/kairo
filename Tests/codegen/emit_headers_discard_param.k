// `--emit-headers` of functions and members with `_` parameters: a `_`
// parameter binds no name, and two `_` in one C++ parameter list are a
// redefinition, so each is named by its position. A C++ file that includes
// the header and calls them compiles.
pub fn two(_: i32, _: i32) -> i32 { return 2 }

pub inline fn three(_: i32, _: i32, _: i32) -> i32 { return 3 }

pub class Box {
    pub var v: i32

    pub inline fn Box(self, _: i32, v: i32, _: i32) { self.v = v }

    pub inline fn pick(const self, _: i32, _: i32) -> i32 { return self.v }
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: %FileCheck %s --check-prefix=HDR < %t.d/h/emit_headers_discard_param.hh
// RUN: printf '#include "emit_headers_discard_param.hh"\nint f() { namespace k = emit_headers_discard_param; k::Box b(1, 2, 3); return k::two(1, 2) + k::three(1, 2, 3) + b.pick(1, 2); }\n' > %t.d/use.cc
// RUN: { %clangxx -std=c++23 -fsyntax-only -I %t.d/h -I %S/../../Lib %t.d/use.cc 2>&1 || true; } | %FileCheck %s --check-prefix=CXX --allow-empty

// HDR: Box(signed int __kairo_discard1, signed int v, signed int __kairo_discard3)
// HDR: pick(signed int __kairo_discard1, signed int __kairo_discard2) const
// HDR: two(signed int __kairo_discard0, signed int __kairo_discard1)
// HDR: three(signed int __kairo_discard0, signed int __kairo_discard1, signed int __kairo_discard2)
// HDR: inline signed int three(signed int __kairo_discard0, signed int __kairo_discard1, signed int __kairo_discard2)

// CXX-NOT: error
