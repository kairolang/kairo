// Two distinct constants of one name, each from its own wildcard import,
// still collide at the use.

import tr_a::*
import tr_other::*

fn main() -> i32 {
    return TR_K
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s -I %S/inputs 2>&1 || true; } | %FileCheck %s
// CHECK: distinct.k:{{[0-9]+}}:{{[0-9]+}}: error [R016E]: ambiguous import: 'TR_K'
