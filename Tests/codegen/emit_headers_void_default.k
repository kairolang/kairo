// `--emit-headers` of functions whose `void` parameter has a default: the
// declaration carries no default for the `void` parameter (the unit class)
// nor for any parameter before it, since C++ admits no defaulted parameter
// before one without; a parameter after it keeps its default. A C++ file
// that includes the header and calls them compiles.
pub fn f(a: void = ()) -> i32 { return 7 }

pub fn g(x: i32 = 1, a: void = (), y: i32 = 2) -> i32 { return x + y }

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: %FileCheck %s --check-prefix=HDR < %t.d/h/emit_headers_void_default.hh
// RUN: printf '#include "emit_headers_void_default.hh"\nint u() { namespace k = emit_headers_void_default; return k::f(__kairo_unit{}) + k::g(1, __kairo_unit{}) + k::g(1, __kairo_unit{}, 3); }\n' > %t.d/use.cc
// RUN: { %clangxx -std=c++23 -fsyntax-only -I %t.d/h -I %S/../../Lib %t.d/use.cc 2>&1 || true; } | %FileCheck %s --check-prefix=CXX --allow-empty

// HDR-NOT: __kairo_default_f_a()
// HDR-NOT: __kairo_default_g_x()
// HDR-NOT: __kairo_default_g_a()
// HDR: signed int f(::__kairo_unit a) noexcept;
// HDR: signed int g(signed int x,{{ ?}}::__kairo_unit a, signed int y = __kairo_default_g_y()) noexcept;

// CXX-NOT: error
