// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --check-prefix=BASE --allow-empty --implicit-check-not=error
// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu haswell 2>&1 || true; } | %FileCheck %s --check-prefix=HSW --implicit-check-not=error
//
// `defined!` is decided per file, from the file's level: inside a
// `@target("avx2")` function, or one at `arch=x86-64-v3`, it answers for
// the file, false in a baseline file and true in a haswell one.

// BASE-NOT: error

@target("avx2")
fn in_avx2() {
    eval if defined!(__AVX2__) {
        // HSW: defined.k:[[@LINE+1]]:9: error [R010E]: "avx2 in the target function"
        compile_error!("avx2 in the target function")
    }
}

@target("arch=x86-64-v3")
fn in_v3() {
    eval if defined!(__AVX2__) {
        // HSW: defined.k:[[@LINE+1]]:9: error [R010E]: "avx2 in the level function"
        compile_error!("avx2 in the level function")
    }
}

fn main() -> i32 { return 0 }
