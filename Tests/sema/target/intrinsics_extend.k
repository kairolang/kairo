// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// A vendor intrinsic called from a function whose own `@target` lacks the
// intrinsic's features (error 18): the fix-it adds them to that string, since
// a second `@target` on the function is an error of its own. Features the
// string already names are not repeated.

ffi "c++" import "immintrin.h"

@target("fma")
fn lowfeat(a: __m256i, b: __m256i) -> __m256i {
    // CHECK: intrinsics_extend.k:[[@LINE+3]]:12: error [SC433E]: '_mm256_add_epi8' needs target feature 'avx2'; 'lowfeat' is not built with it
    // CHECK: fix-it:"{{.*}}intrinsics_extend.k":{[[@LINE-3]]:9-[[@LINE-3]]:14}:"\"fma,avx2\""
    // CHECK: intrinsics_extend.k:[[@LINE+1]]:12: note [I900N]: this function is always inlined, so 'unsafe' cannot make the call valid
    return _mm256_add_epi8(a, b)
}

fn main() -> i32 { return 0 }
