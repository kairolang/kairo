// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// A file whose target line names `avx2`, built at baseline: `defined!`
// follows the file's level, which has `avx2` and what it implies, and not
// `avx512f`.

@set_file_target("avx2")

eval if defined!(__AVX2__) {
    // CHECK: defined_line.k:[[@LINE+1]]:5: error [R010E]: "avx2 is defined"
    compile_error!("avx2 is defined")
}

eval if defined!(__AVX__) {
    // CHECK: defined_line.k:[[@LINE+1]]:5: error [R010E]: "avx is defined"
    compile_error!("avx is defined")
}

eval if defined!(__AVX512F__) {
    compile_error!("avx512f is defined")
}

pub fn f() -> i32 { return 1 }
