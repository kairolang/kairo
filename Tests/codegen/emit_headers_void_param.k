// `--emit-headers` of a function and a method with a `void` parameter: the
// header declares each with its full signature (the `void` parameter as the
// unit class) and defines it inline, forwarding to its twin without the
// `void` parameter, which the header declares too. A C++ file that includes
// the header and calls them compiles.
pub fn log(a: void, x: i32) -> i32 { return x + 1 }

pub class Box {
    pub var v: i32

    pub fn Box(self, v: i32) { self.v = v }

    pub fn add(self, a: void, x: i32) -> i32 { return self.v + x }
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: %FileCheck %s --check-prefix=HDR < %t.d/h/emit_headers_void_param.hh
// RUN: printf '#include "emit_headers_void_param.hh"\nint f() { namespace k = emit_headers_void_param; k::Box b(1); return k::log(__kairo_unit{}, 2) + b.add(__kairo_unit{}, 3); }\n' > %t.d/use.cc
// RUN: { %clangxx -std=c++23 -fsyntax-only -I %t.d/h -I %S/../../Lib %t.d/use.cc 2>&1 || true; } | %FileCheck %s --check-prefix=CXX --allow-empty

// HDR: always_inline{{.*}} add(::__kairo_unit a, signed int x)
// HDR: __kairo_erased_add_1(signed int x)
// HDR: always_inline{{.*}} log(::__kairo_unit a, signed int x)
// HDR: __kairo_erased_log_0(signed int x)
// HDR: always_inline{{.*}} inline signed int log(::__kairo_unit a, signed int x)
// HDR-NEXT: return{{.*}}__kairo_erased_log_0(x);
// HDR: always_inline{{.*}} inline signed int Box::add(::__kairo_unit a, signed int x)
// HDR-NEXT: return{{.*}}__kairo_erased_add_1(x);

// CXX-NOT: error
