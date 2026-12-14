// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not=error
//
// A file with a `@set_file_target` line is compiled at its own level, the
// code that calls through a function value included: in a baseline build a
// closure of this file takes a 256-bit vector by value, and a function of
// the file converts to a function value that does, as every function of the
// file can take one.

@set_file_target("avx2")

// CHECK-NOT: SC435E

fn twice(x: __builtin_f32x8) -> __builtin_f32x8 {
    return x + x
}

pub fn kern(a: *__builtin_f32x8) {
    var f = fn (x: __builtin_f32x8) -> __builtin_f32x8 { return x + x }
    var g                                          = twice
    var h: fn (__builtin_f32x8) -> __builtin_f32x8 = twice
    *a = f(*a)
    *a = g(*a)
    *a = h(*a)
}