// `I::Target` under `I impl PointerItems` is found through PointerItems'
// `derives Iterator` edge. PointerItems is builtin::base::iter's, so the edge
// is read as that module resolved it, never resolved again from this file:
// here `Iterator` would be looked up among this file's names, and the lookup
// that follows the edge would not end.

import builtin::base::iter::*

class <I impl Iterator> Pick requires I impl PointerItems && __builtin_is_integral<I::Target>() {
    var it: I
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo --type-check-only %s 2>&1 | %FileCheck %s --allow-empty
// CHECK-NOT: error
