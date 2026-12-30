// What a function in another file of an import cycle keeps of its argument is
// known, whichever file of the cycle is checked first.
import self::ring_a::ring_size

fn main() -> i32 {
    return ring_size() as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: ring_b.k:8:13: error [SC484E]: a 'Bag' that borrows a temporary initializes 'b', but the temporary is destroyed at the end of the statement
// CHECK: ring_b.k:9:11: error [SC484E]: a slice that borrows a temporary is stored by 'put' past the call, but the temporary is destroyed at the end of the statement
