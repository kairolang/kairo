// An `if` whose arms are untyped integer literals is untyped as an
// argument too: it takes the parameter's type, as it takes a declared
// variable's. Every arm must fit: a parameter one arm overflows refuses it.

fn take(m: u16) -> u16 = m

fn main() -> i32 {
    var ro = true
    var ok = take(if (ro) => 0o444 else => 0o666)
    var three = take(if (ro) => 1 else if (!ro) => 2 else => 3 + 4)
    var bad = take(if (ro) => 1 else => 70000)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: if_literal_arms_arg.k:11:15: error [SC063E]: no matching overload for call to 'take'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type '<literal>' to parameter 'm' of type 'u16'
