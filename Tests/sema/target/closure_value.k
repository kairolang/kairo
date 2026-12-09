// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// A closure is a function value. Code calling through a function
// value is built at the compile line's level, which a `@set_file_target`
// line does not raise, so in a baseline build a closure of this file
// cannot take a 256-bit vector by value, though every function
// of the file can. Through a pointer it can, and its body has the line's
// features.

@set_file_target("avx2")

pub fn kern(a: *__builtin_f32x8) {
    // CHECK: closure_value.k:[[@LINE+3]]:13: error [SC001E]: a function value of type '{{.*}}fn (__builtin_f32x8) -> __builtin_f32x8' needs 'avx' at this file's CPU level
    // CHECK: closure_value.k:[[@LINE+2]]:13: note [I900N]: take the vector by pointer
    // CHECK: closure_value.k:[[@LINE+1]]:13: note [I900N]: a function value passes its arguments at the compile line's level; '@set_file_target' does not change that
    var f = fn (x: __builtin_f32x8) -> __builtin_f32x8 { return x + x }
    var g = fn (x: *__builtin_f32x8) { *x = *x + *x }
    g(a)
}
