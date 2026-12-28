// A call straight through a function pointer field of a C record, or through an
// element of one, is a call of C code: optimized, it has no landing pad, and an
// exception from it is undefined behavior. At -O0 it is an ordinary call and the
// exception passes. The same pointer kept in a variable is a plain `unsafe fn`,
// which may unwind at every level.

ffi "c" import "c_callback_field_call.h"
ffi "c++" import "c_callback_field_call.hh"

fn direct(v: *field_ops, x: i32) -> i32 {
    return unsafe v->act(x)
}

fn element(v: *field_ops, x: i32) -> i32 {
    return unsafe v->tab[1](x)
}

fn kept(v: *field_ops, x: i32) -> i32 {
    var f = v->act
    return unsafe f(x)
}

@unwind
fn passes(x: i32) -> i32 {
    var v: field_ops
    v.act = thrower
    return unsafe v.act(x)
}

fn main() -> i32 {
    return caught(passes, 6) // 7
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: { %kairo %s -O2 --print-ir-no-deps 2>&1 || true; } | %FileCheck %s
// CHECK: signed int direct({{.*}}) noexcept {
// CHECK: __kairo_raw_call(
// CHECK: signed int element({{.*}}) noexcept {
// CHECK: __kairo_raw_call(
// CHECK: signed int kept({{.*}}) noexcept {
// CHECK-NOT: __kairo_raw_call(
// CHECK: signed int passes(
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe; test $? -eq 7
