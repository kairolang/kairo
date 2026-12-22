// A pointer to a runtime array would not carry its length, so taking the
// address of one is SC415E, as writing the pointer type is. The fix views
// the array through a slice.
fn elements(n: usize) {
    var a: [i32; n]
    var *p = &a
    var *c = const &a
    var grid: [[i32; n]; 2]
    var *row = &grid[0]
}

fn no_storage(n: usize) {
    var v: [void; n]
    var *q = &v
}

fn <T> generic(n: usize) {
    var a: [T; n]
    var *p = &a
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: runtime_array_address.k:6:13: error [SC415E]: a pointer to a runtime-sized array has no length; take a slice
// CHECK: fix-it:{{.*}}"a as [i32;]"
// CHECK: runtime_array_address.k:7:13: error [SC415E]
// CHECK: runtime_array_address.k:9:15: error [SC415E]
// CHECK: fix-it:{{.*}}"grid[0] as [i32;]"
// CHECK: runtime_array_address.k:14:13: error [SC415E]
// CHECK: fix-it:{{.*}}"v as [void;]"
// CHECK: runtime_array_address.k:19:13: error [SC415E]
// CHECK: fix-it:{{.*}}"a as [T;]"
// CHECK-NOT: CL001E
