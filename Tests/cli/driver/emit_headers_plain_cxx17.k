// A header with no generic bound is read by a C++17 host: the lowering
// helpers it defines use nothing newer, and the `derives` concept, which
// needs C++20, is not written into it at all.

pub fn add(a: i32, b: i32) -> i32 {
    return a + b
}

fn main() -> i32 {
    return add(1, 2) - 3
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: %FileCheck %s --input-file=%t.d/h/emit_headers_plain_cxx17.hh
// CHECK-NOT: __kairo_derives
// CHECK: add(
// CHECK-NOT: __kairo_derives
// RUN: printf '#include "h/emit_headers_plain_cxx17.hh"\nint f() { return emit_headers_plain_cxx17::add(1, 2); }\n' > %t.d/use.cc
// RUN: %clangxx -std=c++17 -fsyntax-only %t.d/use.cc
