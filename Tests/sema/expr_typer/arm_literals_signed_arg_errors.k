// An `if` or `match` argument whose arms are untyped literals is ranked by
// its worst arm: a negative arm refuses an unsigned parameter, and an arm
// past the parameter's range refuses it, as one literal does.

fn take(x: i16) -> i16 = x
fn take_u(x: u16) -> u16 = x
fn take8(x: i8) -> i8 = x

fn main() -> i32 {
    var ro = true
    var ok = take(if (ro) => -1 else => 2)
    var ok2 = take(match ro {
        case true => -32768
        case false => 32767
    })
    var u = take_u(if (ro) => -1 else => 2)
    var big = take8(if (ro) => -1 else => 128)
    var low = take8(match ro {
        case true => -129
        case false => 1
    })
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: arm_literals_signed_arg_errors.k:16:13: error [SC063E]: no matching overload for call to 'take_u'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type '<literal>' to parameter 'x' of type 'u16'
// CHECK: arm_literals_signed_arg_errors.k:17:15: error [SC063E]: no matching overload for call to 'take8'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type '<literal>' to parameter 'x' of type 'i8'
// CHECK: arm_literals_signed_arg_errors.k:18:15: error [SC063E]: no matching overload for call to 'take8'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type '<literal>' to parameter 'x' of type 'i8'
