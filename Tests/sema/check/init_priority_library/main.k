// A library's `@init_priority(N)` is below the libraries' default, 400: a
// library global above it would run after program globals with a lower N,
// and every library global initializes before the program's.

import os::bad

fn main() -> i32 {
    return bad::late - 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --os-dir=%S/lib_root --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: bad.k:2:16: error [SC395E]: init priority 500 is out of range: a library's is from 102 to 399; 400 is the libraries' default and the program's globals come after it
// CHECK: fix-it:"{{.*}}bad.k":{2:16-2:19}:"399"
