// A `T` copy that the instance's type refuses, though it copies with `copy()`,
// says so at the `T` and names both edits, the second bound included.

fn <T impl Ord> largest(items: [T;]) -> T {
    var best = items[0]
    return best
}

fn main() -> i32 {
    var v: [string] = ["pear", "quince"]
    var s = largest(v)
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: generic_copy_of_copyable_names_bound.k:11:13: error [SC182E]: cannot copy a value of type 'string' in 'largest<string>'
// CHECK: generic_copy_of_copyable_names_bound.k:4:{{[0-9]+}}: note [I900N]: 'string' copies with 'copy()': write 'copy(items[0])' and bound 'T' by 'Copyable' (beside another bound: 'requires T impl Copyable')
