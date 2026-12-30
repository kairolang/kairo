// The initializer of a `const` volatile proves nothing about a later read of
// it: an index and a loop end keep the bounds check, a shift count keeps its
// mask, and an array a loop fills up to one is cleared first. A list whose
// count was compared with the initializer gets storage of that count.

const AT: volatile usize = 2

fn index(a: *[i32; 4]) -> i32 {
    return (*a)[AT]
}

fn index_plain(a: *[i32; 4]) -> i32 {
    const at: usize = 2
    return (*a)[at]
}

fn loop_end(a: *[i32; 4]) -> i32 {
    var s: i32 = 0
    for i in 0..AT {
        s += (*a)[i]
    }

    return s
}

fn shift(x: u32) -> u32 {
    return x << AT
}

fn shift_masked(x: u32, k: usize) -> u32 {
    return x << (k & AT)
}

fn fill(at: usize) -> u8 {
    const n:   volatile usize = 200
    const len: usize          = 200
    var   b:   [u8; len]
    for i in 0..n {
        b[i] = 7
    }

    return b[at]
}

fn list(at: usize) -> i32 {
    const n: volatile usize = 4
    var   a: [i32; n]       = [1, 2, 3, 5]
    return a[at]
}

fn main() -> i32 {
    var a: [i32; 4] = [1, 2, 3, 4]
    var s           = index(&a) + index_plain(&a) + loop_end(&a) + list(3)
    return s + (shift(1) + shift_masked(1, 3)) as i32 + fill(3) as i32
}

// --- lit wiring ---
// RUN: rm -rf %t && mkdir -p %t && cd %t && %kairo %s -O1 --emit llvm-ir -o %t/out.ll
// RUN: %FileCheck %s --input-file=%t/out.ll
// CHECK-LABEL: define {{.*}}5indexE
// CHECK:       [[I:%[^ ]+]] = load volatile i64, ptr @{{.*}}2ATE,
// CHECK:       icmp {{ult|ugt}} i64 [[I]], {{3|4}}
// CHECK:       kairo_rt_index_fail
// CHECK-LABEL: define {{.*}}11index_plainE
// CHECK-NOT:   kairo_rt_index_fail
// CHECK-LABEL: define {{.*}}8loop_endE
// CHECK:       load volatile i64, ptr @{{.*}}2ATE,
// CHECK:       kairo_rt_index_fail
// CHECK-LABEL: define {{.*}}5shiftE
// CHECK:       load volatile i64, ptr @{{.*}}2ATE,
// CHECK:       and i{{32|64}} {{%[^ ]+}}, 31
// CHECK:       shl i32
// CHECK-LABEL: define {{.*}}12shift_maskedE
// CHECK:       load volatile i64, ptr @{{.*}}2ATE,
// CHECK:       and i{{32|64}} {{%[^ ]+}}, 31
// CHECK:       shl i32
// CHECK-LABEL: define {{.*}}4fillE
// CHECK:       alloca [200 x i8], align 16
// CHECK:       call void @llvm.memset{{.*}} i8 0, i64 200,
// CHECK:       load volatile i64, ptr %n,
// CHECK-LABEL: define {{.*}}4listE
// CHECK-NOT:   alloca i8, i64 %
// CHECK:       alloca [16 x i8], align 16
// CHECK-NOT:   alloca i8, i64 %
// CHECK-LABEL: define {{.*}} @main(
