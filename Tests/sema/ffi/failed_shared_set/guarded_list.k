// A header list with a guarded header keeps its own parse: its guard is
// decided by the macros of its own list's headers, and in a shared parse
// other lists' headers would come first. The other three lists are parsed
// as one shared set, which fails on bad.h. The two that do not reach bad.h
// then share one parse, and the list that does is parsed on its own,
// reports the error and keeps no clang instance.
//
// --print-stats counts the sets that hold a clang instance once the files
// are parsed; --threads=1 finishes the header parses before that line. Two
// sets are live: the guarded list's own parse, and the parse the good lists
// share.

import uses_a::*
import uses_b::*
import uses_bad::*
import uses_guarded::*

fn main() -> i32 {
    return fa() + fb() + fbad() + fguard() - 12
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --threads=1 --print-stats 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: [stats] mem: header sets: {{ *}}2 of {{[0-9]+}} live
// CHECK-NOT: error
// CHECK: bad.h:2:15: error [CL001E]: unknown type name 'nosuch_t'
// CHECK-NOT: error
