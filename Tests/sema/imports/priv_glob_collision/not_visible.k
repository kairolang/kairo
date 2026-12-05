// Two wildcard imports each reach a private `digit_pairs` and a private
// `Pair`: neither is visible here, so a use is R047E at the use, as for
// one such import, and no R016E ambiguity.

import pa::*
import pb::*

fn main() -> i32 {
    var p = Pair { v: 1 }
    return digit_pairs[0] + p.v
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -I %S/inputs --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [R016E]"
// CHECK-DAG: not_visible.k:9:13: error [R047E]: 'Pair' is imported but
// CHECK-DAG: not_visible.k:10:12: error [R047E]: 'digit_pairs' is imported but
