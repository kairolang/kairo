// RUN: rm -rf %t.d
// RUN: %kairo %s --emit=llvm-ir -O1 --target=x86_64-linux-musl --cache-dir %t.d
// RUN: %FileCheck %s < %t.d/bounds_ir.ll
//
// A variable lane index is bounds-checked like any other index, inside
// `unsafe` too, and no check is emitted where the fixed-array rule proves
// the index: a `for i in lo..hi` variable with constant bounds.

// CHECK-LABEL: define {{.*}}@{{.*}}proven
// CHECK-NOT: call {{.*}}kairo_rt_index_fail
// CHECK: ret i32
pub fn proven(v: __builtin_i32x4) -> i32 {
    var s = 0
    for i in 0..4 {
        s += v[i]
    }

    return s
}

// CHECK-LABEL: define {{.*}}@{{.*}}in_unsafe
// CHECK: call {{.*}}kairo_rt_index_fail
pub fn in_unsafe(v: __builtin_i32x4, i: usize) -> i32 {
    unsafe {
        return v[i]
    }
}

// CHECK-LABEL: define {{.*}}@{{.*}}mask_write
// CHECK: call {{.*}}kairo_rt_index_fail
pub fn mask_write(v: __builtin_m32x4, i: usize) -> __builtin_m32x4 {
    var m = v
    m[i] = true
    return m
}
