// A header list whose parse fails keeps no clang instance, and `defined!`
// still sees the macros its headers defined: good_g.h defines FSS_GUARD
// before bad.h fails, so the branch below is taken and `pick` is declared.
// The only error is the header's.
//
// --print-stats counts the sets that hold a clang instance once the files
// are parsed; --threads=1 finishes the header parses before that line. One
// set is live: the parse the build's other header lists share. This file's
// list, parsed on its own once the shared parse failed on bad.h, holds none.

ffi "c" import "good_g.h"
ffi "c" import "bad.h"

eval if defined!(FSS_GUARD) {
    fn pick() -> i32 {
        return 1
    }
}

fn main() -> i32 {
    return pick() - 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --threads=1 --print-stats 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: [stats] mem: header sets: {{ *}}1 of {{[0-9]+}} live
// CHECK-NOT: error
// CHECK: bad.h:2:15: error [CL001E]: unknown type name 'nosuch_t'
// CHECK-NOT: error
