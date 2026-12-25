// A right side that may come back proves nothing about the left one, and neither does an
// arm that never returns about what the other one saw.

fn die() -> ! {
    crash!("die")
}

fn a_value(a: i32?, b: i32) -> i32 {
    var n = a ?? b
    return n + a
    // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'a' may be null here
}

fn on_one_path(a: i32?, c: bool) -> i32 {
    var n = a ?? (if c => die() else => 1)
    return n + a
    // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'a' may be null here
}

fn about_another(a: i32?, b: i32?) -> i32 {
    var n = a ?? die()
    return n + b
    // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b' may be null here
}

fn in_the_other_arm(a: i32?) -> i32 {
    var n = if a? => die() else => 1
    return n + a
    // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'a' 
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
