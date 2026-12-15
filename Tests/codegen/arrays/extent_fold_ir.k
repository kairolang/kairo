// A runtime array whose extent Sema knows gets fixed storage: a `const`
// with a constant initializer, a local `var` nothing writes, an expression
// over those. No fit check, no dynamic allocation. A local written after
// its initializer keeps the run-time path. Above the cap the folded array
// takes the heap.

var g: u8 = 0

@no_inline
fn sink(p: *u8) {
    g = *p
}

fn by_const() -> u8 {
    const C = 64
    var a: [u8; C]
    sink(&a[0])
    return a[3]
}

fn by_frozen_var() -> u8 {
    var k: usize = 32
    var b = [7u8; k * 2 + 1]
    sink(&b[0])
    return b[1]
}

fn by_written_var(x: usize) -> u8 {
    var k: usize = 32
    if x > 3 {
        k = x
    }

    var c: [u8; k]
    sink(&c[0])
    return c[1]
}

fn above_cap() -> u8 {
    const BIG = 1 << 20
    var d: [u8; BIG]
    sink(&d[0])
    return d[5]
}

fn main() -> i32 {
    return (by_const() + by_frozen_var() + by_written_var(5) + above_cap()) as i32
}

// --- lit wiring ---
// RUN: rm -rf %t && mkdir -p %t && cd %t && %kairo %s -O1 --emit llvm-ir -o %t/out.ll
// RUN: %FileCheck %s --input-file=%t/out.ll
// CHECK-LABEL: define {{.*}}8by_constEv(
// CHECK:       alloca [64 x i8], align 16
// CHECK-NOT:   __kairo_stack_low
// CHECK-NOT:   __kairo_stack_slow
// CHECK-NOT:   alloca i8, i64 %
// CHECK-LABEL: define {{.*}}13by_frozen_varEv(
// CHECK:       alloca [65 x i8], align 16
// CHECK-NOT:   __kairo_stack_low
// CHECK-NOT:   alloca i8, i64 %
// CHECK-LABEL: define {{.*}}14by_written_varE{{[my]}}(
// CHECK:       __kairo_stack_low
// CHECK:       alloca i8, i64 %
// CHECK-LABEL: define {{.*}}9above_capEv(
// CHECK-NOT:   __kairo_stack_low
// CHECK:       __kairo_stack_slow
// CHECK-NOT:   alloca i8, i64 %
// CHECK:       __kairo_rta_heap
// CHECK-LABEL: define {{.*}} @main(
