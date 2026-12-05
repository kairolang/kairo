// Two modules whose C headers cannot be parsed together: clash_a.h defines
// the macro TAKEN and clash_b.h declares a function of that name. Each
// module's own header list is fine, but every object of the program is
// compiled against the program's headers as one parse, so the clash is an
// error at type check, reported once. The shared parse of the build's header
// lists fails in clash_b.h; that list is then parsed on its own, and the
// other lists still share one parse.
//
// --print-stats counts the sets that hold a clang instance once the files
// are parsed; --threads=1 finishes the header parses before that line. Two
// sets are live: the parse the other lists share, and clash_b.h's own. The
// shared parse that failed holds none.

import uses_clash_a::*
import uses_clash_b::*

fn main() -> i32 {
    return fclash_a() + fclash_b() - 3
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --threads=1 --print-stats 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: [stats] mem: header sets: {{ *}}2 of {{[0-9]+}} live
// CHECK-NOT: error
// CHECK: clash_b.h:2:19: error [CL001E]: expected unqualified-id
// CHECK-NOT: error
