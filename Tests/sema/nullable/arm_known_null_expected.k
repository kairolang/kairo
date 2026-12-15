// A value-producing `if` or `match` in a context that wants a non-null value:
// an arm that reads a place known to be null is refused as any other read of
// it is (SC265E, "always null here"). An arm that may be null keeps the
// conversion error of the whole expression.

fn wrong_if(a: i32?) -> i32 {
    return if a? => 0 else => a
}

fn wrong_match(a: i32?) -> i32 {
    return match a {
        case null => a
        default => 1
    }
}

fn maybe(a: i32?, c: bool) -> i32 {
    return if c => 0 else => a
}

fn fine_if(a: i32?) -> i32 {
    return if a? => a else => 0
}

fn fine_match(a: i32?) -> i32 {
    return match a {
        case null => 0
        default => a
    }
}

fn kept(a: i32?) -> i32? {
    return if a? => 0 else => a
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not='error [' --implicit-check-not='warning ['
// CHECK: arm_known_null_expected.k:7:{{[0-9]+}}: error [SC265E]: 'a' is always null here
// CHECK: arm_known_null_expected.k:12:{{[0-9]+}}: error [SC265E]: 'a' is always null here
// CHECK: arm_known_null_expected.k:18:{{[0-9]+}}: error [SC028E]: cannot convert 'i32?' to 'i32'
