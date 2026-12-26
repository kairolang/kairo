// A slice of plain or const elements is no view of an array of volatile ones: it
// would drop the qualifier, as a pointer to the element would.

fn items(xs: [const i64;]) { }

fn plain_items(xs: [i64;]) { }

fn refused(a: *[volatile i64; 2]) {
    items(*a)
    plain_items(*a)
}

fn accepted(a: *[i64; 2]) {
    items(*a)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: volatile_slice_view.k:9:{{[0-9]+}}: error [SC063E]
// CHECK: volatile_slice_view.k:10:{{[0-9]+}}: error [SC063E]
