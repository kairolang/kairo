// A brace item the module block does not declare is reported at the item.
// The miss stops name resolution, so it stands in a file of its own.

import tr_blk::inner::{nope}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s -I %S/inputs 2>&1 || true; } | %FileCheck %s
// CHECK: block_miss.k:4:24: error [R015E]: 'nope' is not declared in module 'inner'
