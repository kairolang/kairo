// RUN: %if sysroot-wasm32-wasi %{ { %kairo %s --type-check-only --target wasm32-wasi --mcpu=mvp 2>&1 || true; } | %FileCheck %s --check-prefix=MVP --implicit-check-not=error %}
// RUN: %if sysroot-wasm32-wasi %{ { %kairo %s --type-check-only --target wasm32-wasi --mcpu=mvp --mfeatures=+simd128 2>&1 || true; } | %FileCheck %s --check-prefix=SIMD --allow-empty --implicit-check-not=error %}
//
// On wasm32 a module is validated whole when it loads, so a file-scope
// target line may name only features the build's level has,
// as `@target` may.

// SIMD-NOT: error

// MVP: file_line_wasm.k:[[@LINE+3]]:1: error [SC001E]: '@set_file_target("simd128")' needs 'simd128' in the build's level on wasm32
// MVP: file_line_wasm.k:[[@LINE+2]]:1: note [I900N]: a module that contains the instruction does not load on an engine without it, called or not
// MVP: file_line_wasm.k:[[@LINE+1]]:1: note [I900N]: build with the feature instead
@set_file_target("simd128")

pub fn f(a: i32) -> i32 { return a }
