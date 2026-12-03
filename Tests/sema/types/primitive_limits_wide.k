// MIN and MAX of the 256- and 512-bit integers are literals of their own
// type, as `u64::MAX` is a u64 (primitives.mdx, Limits): accepted at that
// type, and narrowing one is the ordinary conversion error.

fn limits() {
    var a: u256 = u256::MAX
    var b: i256 = i256::MIN
    var c: i512 = i512::MIN
    var d: u512 = u512::MAX
    var e: u256 = u512::MAX
    var f: i256 = i512::MIN
    var g: u128 = u256::MAX
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: primitive_limits_wide.k:{{[6-9]}}:
// CHECK: primitive_limits_wide.k:10:19: error [SC028E]: cannot convert 'u512' to 'u256'
// CHECK: primitive_limits_wide.k:11:19: error [SC028E]: cannot convert 'i512' to 'i256'
// CHECK: primitive_limits_wide.k:12:19: error [SC028E]: cannot convert 'u256' to 'u128'
// CHECK-NOT: error
