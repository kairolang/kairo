// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --check-prefix=BASE --implicit-check-not=error
// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu haswell 2>&1 || true; } | %FileCheck %s --check-prefix=AVX2 --allow-empty --implicit-check-not=error
//
// A binding whose function value type is inferred from a function that takes
// or returns a wide lane vector by value is a function value of that type: it
// needs the width's features at the file's level, as a written function value
// type does. The error is at the initializer, the only place the type is
// spelled by the source. A closure initializer is reported once, as a
// closure. A function built with the missing features gets the conversion
// error instead, once.

// AVX2-NOT: error

priv fn hid(v: __builtin_f32x8) -> f32 {
    return v[0]
}

priv fn narrow(v: __builtin_f32x4) -> f32 {
    return v[0]
}

fn main() -> i32 {
    // BASE: fn_value_inferred.k:[[@LINE+2]]:30: error [SC435E]: a function value of type '{{.*}}fn (__builtin_f32x8) -> f32' needs 'avx' at this file's CPU level
    // BASE: fn_value_inferred.k:[[@LINE+1]]:30: note [I900N]: take the vector by pointer
    var g                  = hid
    var n                  = narrow
    var v: __builtin_f32x8
    var w: __builtin_f32x4
    // BASE: fn_value_inferred.k:[[@LINE+1]]:13: error [SC435E]: a function value of type '{{.*}}fn (__builtin_f32x8) -> f32' needs 'avx' at this file's CPU level
    var c = fn(x: __builtin_f32x8) -> f32 { return x[1] }
    return (g(v) + n(w) + c(v)) as i32
}

@target("avx2")
priv fn tk(v: __builtin_f32x8) -> f32 {
    return v[0]
}

// A function built with the features the value lacks: the conversion error
// alone, not a second report at the same binding.
fn conv() -> i32 {
    // BASE: fn_value_inferred.k:[[@LINE+2]]:20: error [SC435E]: 'tk' is built with 'avx' and cannot convert to '{{.*}}fn (__builtin_f32x8) -> f32', which passes its argument at the file's level
    // BASE: fn_value_inferred.k:[[@LINE+1]]:20: note [I900N]: take the vector by pointer
    var t = unsafe tk
    return 0
}
