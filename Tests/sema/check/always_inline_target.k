// An `@always_inline` function built with target features is inlined only
// into code built with all of them: the backend refuses the inlining
// anywhere else. A call from code without them is SC401E, `unsafe` or not
// (`unsafe` states the CPU was checked, which does not make the inlined body
// valid in the caller), with the note at the attribute and a fix-it that
// removes it. A caller with the same features or a superset is accepted.

@always_inline
@target("avx2,fma")
fn fused(a: f64, b: f64, c: f64) -> f64 {
    return a * b + c
}

@target("avx2,fma")
fn same(n: f64) -> f64 {
    return fused(n, n, n)
}

@target("avx2,fma,bmi2")
fn wider(n: f64) -> f64 {
    return fused(n, n, n)
}

fn checked(n: f64) -> f64 {
    // CHECK: always_inline_target.k:[[@LINE+1]]:19: error [SC401E]: '@always_inline' function 'fused' needs target features 'avx2' and 'fma', which 'checked' is not built with: its body cannot be inlined there, and 'unsafe' does not change that
    return unsafe fused(n, n, n)
}

// CHECK: fix-it:"{{.*}}always_inline_target.k":{8:1-8:15}:""
// CHECK: always_inline_target.k:8:1: note [SC401N]: the attribute is here

fn plain(n: f64) -> f64 {
    // CHECK: always_inline_target.k:[[@LINE+1]]:12: error [SC401E]: '@always_inline' function 'fused' needs target features 'avx2' and 'fma', which 'plain' is not built with
    return fused(n, n, n)
}

fn main() -> i32 {
    return (checked(1.0) + plain(1.0) + unsafe same(1.0) + unsafe wider(1.0)) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// The same program through the backend stops at SC401E, never reaching
// the backend's own inlining error.
// RUN: { %kairo %s -c -o %t.o -O1 --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --check-prefix=BE
// BE: error [SC401E]
// BE-NOT: CL001E
