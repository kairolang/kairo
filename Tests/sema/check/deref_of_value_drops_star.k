// `*v` on a value offers to drop the `*` and names where `v` is declared.

fn main() -> i32 {
    var n: i32 = 1
    var x = -(*n)
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: deref_of_value_drops_star.k:5:15: error [SC070E]: cannot dereference non-pointer type 'i32'
// CHECK: fix-it:"{{.*}}":{5:15-5:16}:""
// CHECK: deref_of_value_drops_star.k:4:9: note [I900N]: 'n' is declared here
