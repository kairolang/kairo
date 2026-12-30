// The binder of `for i in 0..a.size()` over a runtime array indexes it with
// no bounds check when the body never writes `i`: the length is fixed when
// the array is built. A written binder, or another array's length, keeps
// the check.

@no_inline
fn sink(p: *i64) { }

fn proven(n: usize) -> i64 {
    var a: [i64; n]
    var s: i64 = 0
    for i in 0..a.size() {
        sink(&a[i])
        s += a[i]
    }

    return s
}

fn written(n: usize) -> i64 {
    var a: [i64; n]
    var s: i64 = 0
    for i in 0..a.size() {
        i += 1
        sink(&a[i])
        s += a[i]
    }

    return s
}

fn other(n: usize, m: usize) -> i64 {
    var a: [i64; n]
    var b: [i64; m]
    var s: i64 = 0
    for i in 0..a.size() {
        sink(&b[i])
        s += b[i]
    }

    return s
}

fn main() -> i32 {
    return (proven(3) + written(3) + other(2, 3)) as i32
}

// --- lit wiring ---
// RUN: rm -rf %t && mkdir -p %t && cd %t && %kairo %s -O1 --emit llvm-ir -o %t/out.ll 2>&1
// RUN: %FileCheck %s --input-file=%t/out.ll
// CHECK-LABEL: define {{.*}}6provenE{{[my]}}(
// CHECK-NOT:   kairo_rt_index_fail
// CHECK-LABEL: define {{.*}}7writtenE{{[my]}}(
// CHECK:       kairo_rt_index_fail
// CHECK-LABEL: define {{.*}}5otherE{{[my][my]}}(
// CHECK:       kairo_rt_index_fail
// CHECK-LABEL: define {{.*}} @main(
