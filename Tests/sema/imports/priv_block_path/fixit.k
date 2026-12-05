// The step's R047E offers making the block `pub`.

import pb_src::cache::f

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s -I %S/inputs 2>&1 || true; } | %FileCheck %s
// CHECK: fixit.k:3:16: error [R047E]: 'cache' is declared private in its module, so nothing in it can be imported here
// CHECK: fix-it:"{{.*}}pb_src.k":{1:1-1:5}:"pub"
// CHECK: pb_src.k:1:13: note [R047N]: 'cache' is declared here
