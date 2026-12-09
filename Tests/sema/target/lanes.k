// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// A lane vector passes by value between two functions of one file only
// when their keys for it are equal: inside a file only
// `@target` makes them differ. On x86-64 the key of a 256-bit vector is
// `avx`, of a 512-bit one `avx512f` and `avx`; 128 bits has none. A level
// counts with its features.

struct Two {
    var a: __builtin_f32x8
}

@target("avx2")
fn wide(a: __builtin_f32x8) -> f32 { return a[0] }

@target("avx2")
fn wide_ret() -> __builtin_f32x8 { return __builtin_simd_splat<__builtin_f32x8>(1.0) }

fn base(a: __builtin_f32x8) -> f32 { return a[0] }

@target("avx2")
fn rec(t: Two) -> f32 { return t.a[0] }

@target("avx2")
fn mask(m: __builtin_m32x8) -> bool { return __builtin_simd_any(m) }

@target("avx2")
fn opt(v: __builtin_f32x8?) -> bool { return v? }

@target("avx2")
fn narrow(a: __builtin_f32x4) -> f32 { return a[0] }

@target("avx512f")
fn w512(a: __builtin_f32x16) -> f32 { return a[0] }

@target("arch=x86-64-v3")
fn v3(a: __builtin_f32x8) -> f32 { return a[0] }

fn from_base(a: __builtin_f32x8, b: __builtin_f32x4, t: Two, m: __builtin_m32x8) -> f32 {
    // CHECK: lanes.k:[[@LINE+4]]:20: error [SC001E]: '__builtin_f32x8' is passed by value between 'wide' (built with 'avx') and 'from_base' (built without)
    // CHECK: lanes.k:14:1: note [I900N]: 'wide' has '@target("avx2")' here
    // CHECK: lanes.k:[[@LINE-3]]:1: note [I900N]: 'from_base' is built at the file's level
    // CHECK: lanes.k:[[@LINE+1]]:20: note [I900N]: pass a pointer, or give both the same '@target'
    var r = unsafe wide(a)
    // CHECK: lanes.k:[[@LINE+1]]:20: error [SC001E]: '__builtin_f32x8' is passed by value between 'wide_ret' (built with 'avx') and 'from_base' (built without)
    var s = unsafe wide_ret()
    // CHECK: lanes.k:[[@LINE+1]]:20: error [SC001E]: 'Two' is passed by value between 'rec' (built with 'avx') and 'from_base' (built without)
    var u = unsafe rec(t)
    // CHECK: lanes.k:[[@LINE+1]]:20: error [SC001E]: '__builtin_m32x8' is passed by value between 'mask' (built with 'avx') and 'from_base' (built without)
    var w = unsafe mask(m)
    // CHECK: lanes.k:[[@LINE+1]]:20: error [SC001E]: '__builtin_f32x8?' is passed by value between 'opt' (built with 'avx') and 'from_base' (built without)
    var o = unsafe opt(a)
    // CHECK: lanes.k:[[@LINE+1]]:20: error [SC001E]: '__builtin_f32x8' is passed by value between 'v3' (built with 'avx') and 'from_base' (built without)
    var x = unsafe v3(a)
    // 128 bits has one form at every x86-64 level.
    var n = unsafe narrow(b)
    return r + n
}

@target("avx2")
fn to_base(a: __builtin_f32x8) -> f32 {
    // CHECK: lanes.k:[[@LINE+3]]:12: error [SC001E]: '__builtin_f32x8' is passed by value between 'to_base' (built with 'avx') and 'base' (built without)
    // CHECK: lanes.k:[[@LINE-2]]:1: note [I900N]: 'to_base' has '@target("avx2")' here
    // CHECK: lanes.k:19:1: note [I900N]: 'base' is built at the file's level
    return base(a) + wide(a)
}

@target("avx2")
fn to_512(a: __builtin_f32x16) -> f32 {
    // CHECK: lanes.k:[[@LINE+2]]:19: error [SC001E]: '__builtin_f32x16' is passed by value between 'w512' (built with 'avx512f') and 'to_512' (built without)
    // CHECK: lanes.k:[[@LINE-2]]:1: note [I900N]: 'to_512' has '@target("avx2")' here
    return unsafe w512(a)
}

fn main() -> i32 { return 0 }
