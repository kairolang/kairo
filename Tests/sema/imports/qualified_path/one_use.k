// A module named by its full path needs no import: std::io is loaded for
// this file and the call resolves, with nothing reported.

fn main() -> i32 {
    std::io::println("one")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 \
// RUN:   | %FileCheck %s --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
