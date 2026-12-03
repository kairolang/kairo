// One module imports a header that does not exist; two more import good
// headers. The shared parse of the build's header lists stops at the missing
// header. The lists that do not name it still share one parse; the list
// that does is parsed on its own, reports the header at its import, and
// keeps no clang instance.
//
// --print-stats counts the sets that hold a clang instance once the files
// are parsed; --threads=1 finishes the header parses before that line. One
// set is live: the parse the good lists share.

import uses_a::*
import uses_b::*
import uses_missing::*

fn main() -> i32 {
    return fa() + fb() + fmissing() - 3
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --threads=1 --print-stats 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: [stats] mem: header sets: {{ *}}1 of {{[0-9]+}} live
// CHECK-NOT: error
// CHECK: uses_missing.k:2:16: error [CL001E]: 'no_such_header.h' file not found
// CHECK-NOT: error
