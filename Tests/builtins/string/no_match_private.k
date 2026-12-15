// The miss sentinel of the string byte scanners is private: a Pattern
// reports a miss as null, so nothing outside the library names it.

fn main() -> i32 {
    var x = NO_MATCH
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
// CHECK: no_match_private.k:5:13: error [R047E]: 'NO_MATCH' is imported but is declared private in its module
