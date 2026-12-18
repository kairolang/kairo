// A misspelled field of a generic instance that names the enclosing
// parameter is a missing member, not a '.' after a type.

struct <T> Rec { var f: u8; var g: T }

fn <T> pos() -> usize {
    return offsetof Rec<T>.h
}

fn main() -> i32 {
    return pos<i32>() as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: error [{{[A-Z0-9]+}}]: {{.*}}'h'
// CHECK-NOT: cannot follow a type
