// A module named like a C function of an unaliased ffi import: `import sqrt`
// beside the `sqrt` of <math.h>. One name, two entities, no ambiguity: a
// `::` step needs a scope, so `sqrt::helper` is the module's; a call is
// the C function's. The same in expression and in type position.

ffi "c" import "math.h"

import sqrt

fn main() -> i32 {
    var t: sqrt::Thing = sqrt::Thing()
    var r: f64         = sqrt(4.0)
    if sqrt::helper() != 40 || t.v != 2 || r != 2.0 {
        return 1
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: cd %S && %kairo main.k -o %t.exe
// RUN: %t.exe
