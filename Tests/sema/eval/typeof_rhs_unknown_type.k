// A type on the right of a typeof comparison that names nothing is reported by
// name, as in any type position.
fn unknown(x: i32) -> i32 {
    // CHECK: typeof_rhs_unknown_type.k:[[@LINE+1]]:25: error [R021E]: unknown type name 'Missing'
    eval if typeof x == Missing? {
        return 1
    }

    return 0
}

fn main() -> i32 {
    return unknown(1)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
