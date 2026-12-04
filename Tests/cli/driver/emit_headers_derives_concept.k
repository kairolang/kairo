// A header whose generic function is bounded by `derives` defines the
// concept its head names, behind its own guard and a C++20 check: a header
// is read at its host's language level, and one C++ TU may include several
// Kairo headers that each define it.

pub class Base {
    pub fn Base(self) {}
}

pub class Mid derives Base {
    pub fn Mid(self) {}
}

pub fn <T> kind(const x: T) -> i32 requires T derives Base {
    return 1
}

fn main() -> i32 {
    return kind<Mid>(Mid()) - 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: %FileCheck %s --input-file=%t.d/h/emit_headers_derives_concept.hh
// CHECK: #ifndef __KAIRO_DERIVES_CONCEPT
// CHECK-NEXT: #define __KAIRO_DERIVES_CONCEPT
// CHECK-NEXT: #if __cplusplus >= 202002L
// CHECK-NEXT: template{{ ?}}<class T, class B> concept __kairo_derives = __is_base_of(B, T);
// CHECK-NEXT: #endif
// CHECK-NEXT: #endif
// CHECK: requires{{ ?}}(::__kairo_derives<T,{{ ?}}::emit_headers_derives_concept::Base>{{ ?}}){{ ?}}signed int kind(
// RUN: printf '#include "h/emit_headers_derives_concept.hh"\n#include "h/emit_headers_derives_concept.hh"\nint f() { return 0; }\n' > %t.d/use.cc
// RUN: %clangxx -std=c++20 -fsyntax-only %t.d/use.cc
