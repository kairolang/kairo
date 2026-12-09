// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// The function value conversion: a function built with `avx` that takes a 256-bit
// vector by value cannot become a function value, which passes its
// argument at the file's level, even where `unsafe` allows
// dropping its features. Its 128-bit twin can.

@target("avx2")
fn k(v: __builtin_f32x8) -> f32 { return v[0] }

@target("avx2")
fn k4(v: __builtin_f32x4) -> f32 { return v[0] }

fn main() -> i32 {
    // CHECK: fn_value_convert.k:[[@LINE+2]]:20: error [SC001E]: 'k' is built with 'avx' and cannot convert to 'unsafe fn (__builtin_f32x8) -> f32', which passes its argument at the file's level
    // CHECK: fn_value_convert.k:[[@LINE+1]]:20: note [I900N]: take the vector by pointer
    var g = unsafe k
    var h = unsafe k4
    return 0
}
