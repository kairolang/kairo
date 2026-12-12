// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// An `inline` or generic function with no `@target` of its own adapts to
// a caller with more features: a 256-bit lane vector passes it by value
// from a `@target("avx2")` function. A function that is neither keeps
// the by-value rule, and so does the other direction, a baseline caller
// and an `inline` callee built with `avx2`.

pub inline fn add8(a: __builtin_f32x8, b: __builtin_f32x8) -> __builtin_f32x8 {
    return a + b
}

fn <V> same(a: V) -> V requires __builtin_simd_is_vector<V>() {
    return __builtin_simd_max(a, a)
}

fn plain(a: __builtin_f32x8) -> __builtin_f32x8 {
    return a
}

@target("avx2")
inline fn hot_inline(a: __builtin_f32x8) -> __builtin_f32x8 {
    return a
}

@target("avx2")
fn kern(p: *__builtin_f32x8) {
    *p = add8(*p, same(*p))
    // CHECK: adapt_inline.k:[[@LINE+1]]:10: error [SC001E]: '__builtin_f32x8' is passed by value between 'kern' (built with 'avx') and 'plain' (built without)
    *p = plain(*p)
}

fn base(p: *__builtin_f32x8) {
    // CHECK: adapt_inline.k:[[@LINE+1]]:17: error [SC001E]: '__builtin_f32x8' is passed by value between 'hot_inline' (built with 'avx') and 'base' (built without)
    *p = unsafe hot_inline(*p)
}

fn main() -> i32 { return 0 }
