// An open range over a typed bound converts to no other element type: the
// parameter's RangeTo<usize> takes no i32 bound.

fn upto(r: RangeTo<usize>) -> usize = r.end

fn main() -> i32 {
    var lo: i32 = 1
    var a = upto(..lo)
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: open_range_typed_bound_argument_errors.k:8:13: error [SC063E]: no matching overload for call to 'upto'
// CHECK-NOT: error [
