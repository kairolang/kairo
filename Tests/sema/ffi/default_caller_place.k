// A C++ default that is the place of the call is no constant: a call that names
// a later argument cannot have it filled in, and says so

ffi "c++" import "inputs/default_caller_place.hh"

fn main() -> i32 {
    return line_and(n: 3)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
// CHECK: default_caller_place.k:7:{{[0-9]+}}: error [SC107E]
