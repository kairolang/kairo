// The arms of a value `if`, `match` or `try` unify with each other before
// the slot sees them, so an upcast or a widening in one arm is redundant
// (SC031W) only when the arms have the same type without it. Two siblings
// meet in their base only through the cast.

class Shape { var x: i32 = 0 }
class Circle derives Shape { }
class Square derives Shape { }

fn needed(c: *Circle?, s: *Square, k: i32, small: i32, wide: u32) {
    var a: *Shape = if (c != &null) => (c as *Shape) else => s
    var b: *Shape = if (k == 0) => s else => (unwrap!(c) as *Shape)
    var d: *Shape = match k {
        case 0 => (unwrap!(c) as *Shape)
        default => s
    }

    var e: i64 = if (k == 0) => (small as i64) else => wide
    var f: i64 = match k {
        case 0 => wide
        default => (small as i64)
    }
}

fn redundant(c: *Circle, b: *Shape, k: i32, small: i32, wide: i64) {
    var a: *Shape = if (k == 0) => (c as *Shape) else => b
    var d: i64 = match k {
        case 0 => wide
        default => (small as i64)
    }
}

// --- lit wiring ---
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --implicit-check-not='SC031W' --implicit-check-not='error ['
// CHECK: redundant_cast_arm.k:26:37: warning [SC031W]: redundant cast: '*Circle' converts to '*Shape' implicitly
// CHECK: redundant_cast_arm.k:29:21: warning [SC031W]: redundant cast: 'i32' converts to 'i64' implicitly
