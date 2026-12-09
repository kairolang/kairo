// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// A vendor intrinsic is an imported function the backend must inline, built
// with its own target features. Called from code without them it is error
// 18, inside `unsafe` too: no check can make the inlined body valid. A
// `@target` function may call it, with the features named or implied
// (`avx2` implies `avx` and `sse4.2`), and a 256-bit value crosses no call
// there.

ffi "c++" import "immintrin.h"

fn plain(a: __m256i, b: __m256i) -> __m256i {
    // CHECK: intrinsics.k:[[@LINE+3]]:19: error [SC001E]: '_mm256_add_epi8' needs target feature 'avx2'; 'plain' is not built with it
    // CHECK: fix-it:"{{.*}}intrinsics.k":{[[@LINE-2]]:1-[[@LINE-2]]:1}:"@target(\"avx2\")\n"
    // CHECK: intrinsics.k:[[@LINE+1]]:19: note [I900N]: this function is always inlined, so 'unsafe' cannot make the call valid
    return unsafe _mm256_add_epi8(a, b)
}

@target("avx2")
fn named(a: __m256i, b: __m256i) -> __m256i {
    return _mm256_add_epi8(a, b)
}

// `avx2` implies the `avx` and `sse4.2` intrinsics.
@target("avx2")
fn implied(a: __m256, b: __m256, c: __m128i, d: __m128i) -> __m128i {
    var s = _mm256_add_ps(a, b)
    return _mm_cmpgt_epi64(c, d)
}

@target("arch=x86-64-v3")
fn by_level(a: __m256i, b: __m256i) -> __m256i {
    return _mm256_add_epi8(a, b)
}

fn main() -> i32 { return 0 }
