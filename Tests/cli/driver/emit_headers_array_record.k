// The C++ view of a fixed array held by a generic record or pointed at:
// in the generated header it is the array record, `::__kairo_arr<E, N>`,
// with the array's size, alignment and layout. A C++ includer assigns one
// from a raw array, binds it to `const int (&)[2]`, indexes it and passes
// its address; a raw array field stays a raw array.

pub struct <T> Box { var x: T }

pub struct Holder {
    var b:   Box<[i32; 2]>
    var raw: [i32; 2]
    var p:   *[i32; 2]
}

pub fn first(p: *[i32; 2]) -> i32 { return (*p)[0] }

fn main() -> i32 {
    var a: [i32; 2] = [1, 2]
    var h = Holder { b: Box<[i32; 2]> { x: [3, 4] }, raw: [5, 6], p: &a }
    return first(h.p) + h.b.x[1] - 5
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: %FileCheck %s --input-file=%t.d/h/emit_headers_array_record.hh
// CHECK: struct __kairo_arr {
// CHECK: Box<{{ ?}}::__kairo_arr<signed int, 2>{{ ?}}> b;
// CHECK: signed int raw[2]
// CHECK: ::__kairo_arr<signed int, 2>{{ ?}}* p
// CHECK: signed int first(::__kairo_arr<signed int, 2>{{ ?}}* p)
// RUN: printf '#include "h/emit_headers_array_record.hh"\nnamespace m = emit_headers_array_record;\nint f(m::Holder& h) { int raw[2] = {1, 2}; h.b.x = raw; const int (&r)[2] = h.b.x; static_assert(sizeof(h.b.x) == sizeof(int[2]) && alignof(decltype(h.b.x)) == alignof(int[2])); int (&rr)[2] = h.raw; h.p = &h.b.x; return r[0] + rr[1] + h.b.x[1] + m::first(h.p); }\n' > %t.d/use.cc
// RUN: %clangxx -std=c++20 -fsyntax-only %t.d/use.cc
