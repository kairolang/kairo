// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not=error
//
// A closure is a function value. A file with a `@set_file_target` line is
// compiled at its own level, the code that calls through a function value
// included, so in a baseline build a closure of this file takes a 256-bit
// vector by value, as every function of the file can. Through a pointer
// too, and its body has the line's features.

@set_file_target("avx2")

pub fn kern(a: *__builtin_f32x8) {
    // CHECK-NOT: SC435E
    var f = fn (x: __builtin_f32x8) -> __builtin_f32x8 { return x + x }
    var g = fn (x: *__builtin_f32x8) { *x = *x + *x }
    g(a)
}