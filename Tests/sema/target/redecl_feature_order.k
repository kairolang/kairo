// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// Redeclarations agree when they build the function with the same features:
// the order the `@target` string lists them in is no difference; a different
// set is still SC462E.

@target("avx2,fma")
fn reordered(a: i32) -> i32

@target("fma,avx2")
fn reordered(a: i32) -> i32 { return a }

@target("avx2")
fn narrower(a: i32) -> i32

// CHECK: redecl_feature_order.k:[[@LINE+3]]:1: error [SC462E]: 'narrower' is redeclared with different target features: 'avx2,fma' here, 'avx2' before
// CHECK: redecl_feature_order.k:[[@LINE-4]]:1: note [I900N]: previous declaration of 'narrower' is here
@target("avx2,fma")
fn narrower(a: i32) -> i32 { return a }

fn main() -> i32 { return 0 }
