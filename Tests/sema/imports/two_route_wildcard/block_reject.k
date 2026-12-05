// A wildcard over a module block keeps each declaration's visibility, and
// takes only the block's declarations, not the file's.

import tr_blk::inner::*

fn main() -> i32 {
    return hidden() + outer()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s -I %S/inputs 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: block_reject.k:7:12: error [R047E]
// CHECK-DAG: block_reject.k:7:23: error [R020E]
