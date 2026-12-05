// A wildcard over a module block keeps each declaration's visibility, and
// a brace item the block does not declare is reported at the item.

import tr_blk::inner::*
import tr_blk::inner::{nope}

fn main() -> i32 {
    return hidden() + outer()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s -I %S/inputs 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: block_reject.k:5:24: error [R015E]: 'nope' is not declared in module 'inner'
// CHECK-DAG: block_reject.k:8:12: error [R047E]
// CHECK-DAG: block_reject.k:8:23: error [R020E]
