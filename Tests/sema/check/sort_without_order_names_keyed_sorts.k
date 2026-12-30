// `sort` on elements with no order names the two sorts that are given one.

fn main() -> i32 {
    var v: [(i32, string)] = []
    v.sort()
    v.sort_unstable()
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: sort_without_order_names_keyed_sorts.k:5:5: error [SC153E]: 'sort' cannot be called on
// CHECK: sort_without_order_names_keyed_sorts.k:5:5: note [I900N]: 'sort_by_key' sorts by a key that has an order, 'sort_by' by a comparison you write
// CHECK: sort_without_order_names_keyed_sorts.k:6:5: error [SC153E]: 'sort_unstable' cannot be called on
// CHECK: sort_without_order_names_keyed_sorts.k:6:5: note [I900N]: 'sort_by_key' sorts by a key that has an order, 'sort_by' by a comparison you write
