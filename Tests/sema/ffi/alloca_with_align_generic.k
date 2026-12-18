// RUN: { %kairo --type-check-only %s || true; } | %FileCheck %s --allow-empty
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe

fn <T> frame_size() -> usize {
    var p = __builtin_alloca_with_align(sizeof T, 8 * alignof T)
    return sizeof T
}

fn main() -> i32 {
    if frame_size<i32>() != 4 {
        return 1
    }
    return 0
}

// CHECK-NOT: error
