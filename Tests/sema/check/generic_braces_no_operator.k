// A shift, an operator on bits and `%` with an operand known only at run time, in braces
// of a generic body, where the specialization gives the field a float. A float has none
// of the three, so braces on the concrete type refuse each, and so do these.

struct AloneReal { var k: f64 }
struct <T> Real { var v: T; var k: i32 }
struct <T> Real<*T> { var v: *T; var k: f64 }

eval if defined!(CONCRETE) {
    fn <T> shifted(t: T, n: i32) -> AloneReal {
        return AloneReal { k: 1 << n }
    }

    fn <T> bits(t: T, n: i32) -> AloneReal {
        return AloneReal { k: 7 & (if n > 3 => n else => 3) }
    }

    fn <T> remainder(t: T, n: i32) -> AloneReal {
        return AloneReal { k: (if n > 3 => 7 else => 8) % n }
    }
} else {
    fn <T> shifted(t: T, n: i32) -> Real<T> {
        return Real<T> { v: t, k: 1 << n }
    }

    fn <T> bits(t: T, n: i32) -> Real<T> {
        return Real<T> { v: t, k: 7 & (if n > 3 => n else => 3) }
    }

    fn <T> remainder(t: T, n: i32) -> Real<T> {
        return Real<T> { v: t, k: (if n > 3 => 7 else => 8) % n }
    }
}

fn main() -> i32 {
    var y: i32 = 3
    shifted(&y, 5)
    bits(&y, 5)
    remainder(&y, 5)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo %s -DCONCRETE --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=ALONE
// CHECK-NOT: error
// CHECK: k:37:5: error [SC028E]: field 'k' of 'Real<*i32>' is a 'f64', and
// CHECK-NOT: error
// CHECK: k:38:5: error [SC028E]: field 'k' of 'Real<*i32>' is a 'f64', and
// CHECK-NOT: error
// CHECK: k:39:5: error [SC028E]: field 'k' of 'Real<*i32>' is a 'f64', and
// CHECK-NOT: error
// ALONE-NOT: error
// ALONE: k:11:{{[0-9]+}}: error [SC067E]: shift operands must be integers
// ALONE-NOT: error
// ALONE: k:15:{{[0-9]+}}: error [SC067E]: bitwise operators require
// ALONE-NOT: error
// ALONE: k:19:{{[0-9]+}}: error [SC067E]: '%' requires integer operands
// ALONE-NOT: error
