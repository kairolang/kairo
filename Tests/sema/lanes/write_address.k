// What a write to a lane yields is the lane: it has no address either.

type I4 = __builtin_i32x4

fn bump(@inout x: i32) {
    x += 100
}

fn main() -> i32 {
    var v: I4 = [1, 2, 3, 4]
    var *a    = &(v[1] = 9)
    // CHECK: write_address.k:[[@LINE-1]]:{{[0-9]+}}: error [SC420E]: a lane of '__builtin_i32x4' has no address
    var *b = &++v[1]
    // CHECK: write_address.k:[[@LINE-1]]:{{[0-9]+}}: error [SC420E]: a lane of '__builtin_i32x4' has no address
    var *c = &++(v[1] += 2)
    // CHECK: write_address.k:[[@LINE-1]]:{{[0-9]+}}: error [SC420E]: a lane of '__builtin_i32x4' has no address
    bump(&(v[1] |= 2))
    // CHECK: write_address.k:[[@LINE-1]]:{{[0-9]+}}: error [SC420E]: a lane of '__builtin_i32x4' has no address
    var n: i32 = 0
    bump(&(n = 1))
    // CHECK-NOT: error
    return n + *a + *b + *c + v[0]
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
