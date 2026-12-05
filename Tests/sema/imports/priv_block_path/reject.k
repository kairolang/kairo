// An import path that steps through another file's `priv` module block is
// refused at the step, whatever the form: a symbol path, a brace list, a
// wildcard over the block, a nested brace item, a two-step path. A `pub`
// member does not make its block visible. A `prot` block of a file with no
// module.k is visible to no other file either.

import pb_src::cache::f
import pb_src::cache::{f as f2}
import pb_src::cache::*
import pb_src::{cache::deep::g}
import pb_src::cache::deep::g as g2
import pb_src::guarded::p
import pm::pm_src::inside::q

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s -I %S/inputs 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: reject.k:7:16: error [R047E]: 'cache' is declared private in its module, so nothing in it can be imported here
// CHECK-DAG: reject.k:8:16: error [R047E]: 'cache'
// CHECK-DAG: reject.k:9:16: error [R047E]: 'cache'
// CHECK-DAG: reject.k:10:17: error [R047E]: 'cache'
// CHECK-DAG: reject.k:11:16: error [R047E]: 'cache'
// CHECK-DAG: reject.k:12:16: error [R047E]: 'guarded' is declared protected, and its file is in no module
// CHECK-DAG: reject.k:13:20: error [R047E]: 'inside' is declared protected: visible only in the files of its module
// CHECK-DAG: pb_src.k:1:13: note [R047N]: 'cache' is declared here
// CHECK-DAG: pb_src.k:9:13: note [R047N]: 'guarded' is declared here
// CHECK-DAG: pm_src.k:1:13: note [R047N]: 'inside' is declared here
// CHECK-DAG: warning [SC272W]: 'guarded' is 'prot', but its file has no module.k above it
