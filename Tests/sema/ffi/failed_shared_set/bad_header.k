// One module's C header has an error; two more modules import good headers.
// A build parses its header lists as one shared set, and here that parse
// fails on bad.h. The lists that do not reach bad.h still share one parse.
// The list that does is parsed on its own: it reports the error, and it
// keeps no clang instance, since nothing is imported from a set that failed.
//
// Parsing every list on its own when the shared parse fails would keep one
// clang AST per list, each holding everything that list's headers include:
// with a hundred lists over large headers, a hundred times the shared parse.
//
// --print-stats counts the sets that hold a clang instance once the files
// are parsed; --threads=1 finishes the header parses before that line. One
// set is live: the parse the good lists share.

import uses_a::*
import uses_b::*
import uses_bad::*

fn main() -> i32 {
    return fa() + fb() + fbad() - 3
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --threads=1 --print-stats 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: [stats] mem: header sets: {{ *}}1 of {{[0-9]+}} live
// CHECK-NOT: error
// CHECK: bad.h:2:15: error [CL001E]: unknown type name 'nosuch_t'
// CHECK-NOT: error
