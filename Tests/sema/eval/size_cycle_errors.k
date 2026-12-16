// A length that reads a record's size needs that record complete first. Two
// records that measure each other, or one that measures a record holding it by
// value, have no such order.

struct A { pub var b: [u8; sizeof B] }
struct B { pub var a: [u8; sizeof A] }

struct Inner { pub var o: [u8; alignof Outer] }
struct Outer { pub var i: Inner }

class Sig {
    pub var n: i32 = 0
    fn take(const self, const b: [u8; sizeof Holds]) -> i32 {
        return b[0]
    }
}

struct Holds { pub var s: Sig = Sig() }

// A pointer to the other record needs no size of it.
struct Head { pub var t: [u8; sizeof Tail] }
struct Tail { pub var h: *Head? }

fn main() -> i32 {
    return (sizeof Head) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: size_cycle_errors.k:5:23: error [SC195E]: this type reads the size of 'B', and 'B' needs 'A' complete; inside its own definition 'A' is not complete yet, so no order of the declarations can compute it
// CHECK-NEXT: size_cycle_errors.k:6:{{[0-9]+}}: note [SC195N]: 'B' is declared here
// CHECK: size_cycle_errors.k:6:23: error [SC195E]: this type reads the size of 'A', and 'A' needs 'B' complete
// CHECK: size_cycle_errors.k:8:27: error [SC195E]: this type reads the size of 'Outer', and 'Outer' needs 'Inner' complete
// CHECK: size_cycle_errors.k:13:{{[0-9]+}}: error [SC195E]: this type reads the size of 'Holds', and 'Holds' needs 'Sig' complete
