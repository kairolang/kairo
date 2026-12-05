class <U> Box {
    pub var v: U

    eval static fn n() -> usize {
        return 3
    }
}

fn main() -> i32 {
    var e: [i32; Box::n()]
    return 0
}

// An array length naming generic `Box` with no list before `::` is R032E
// from type resolution, which stops the file before the checks, so this
// case sits apart from generic_path_no_list_expr.k's expression cases.

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not="error ["
// CHECK: generic_path_no_list_extent.k:10:18: error [R032E]: 'Box' requires at least 1 generic argument(s), but 0 were given
// CHECK: generic_path_no_list_extent.k:1:1: note [R032N]: declared here
