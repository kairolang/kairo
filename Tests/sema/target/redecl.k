// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// Every declaration of a function states the same `@target`:
// a caller that saw one declaration assumes its features. `@target` is
// no overload axis and there is no automatic multi-versioning: two
// definitions that differ only in it are one function defined twice
// (R029E).

fn proto(a: i32) -> i32

// CHECK: redecl.k:[[@LINE+3]]:1: error [SC001E]: 'proto' is redeclared with different target features: 'avx2' here, none before
// CHECK: redecl.k:9:1: note [I900N]: previous declaration of 'proto' is here
@target("avx2")
fn proto(a: i32) -> i32 { return a }

@target("avx2")
fn same(a: i32) -> i32

@target("avx2")
fn same(a: i32) -> i32 { return a }

@target("avx2,fma")
fn two(a: i32) -> i32

// CHECK: redecl.k:[[@LINE+3]]:1: error [SC001E]: 'two' is redeclared with different target features: 'avx2' here, 'avx2,fma' before
// CHECK: redecl.k:23:1: note [I900N]: previous declaration of 'two' is here
@target("avx2")
fn two(a: i32) -> i32 { return a }

@target("avx2")
fn kernel(a: i32) -> i32 { return a }

// CHECK: redecl.k:[[@LINE+3]]:1: error [R029E]: redefinition of 'kernel'
// CHECK: redecl.k:[[@LINE-3]]:1: note [R029N]: previous definition of 'kernel' is here
@target("avx512f")
fn kernel(a: i32) -> i32 { return a }

fn main() -> i32 { return 0 }
