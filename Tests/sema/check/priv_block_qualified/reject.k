// A qualified name that steps through another file's `priv` module block
// is refused at the step, in an expression and in a type: a call, a
// function as a value, a type, a nested block, a construction. A `pub`
// member does not make its block visible. A `prot` block is refused
// outside its module.

import qb_src
import qm::qm_src

fn main() -> i32 {
    var a = qb_src::cache::f()
    var c = qb_src::cache::f
    var t: qb_src::cache::T = qb_src::cache::T()
    var g = qb_src::cache::deep::g()
    var q = qm_src::inside::q()
    var u: qm_src::inside::U = qm_src::inside::U()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// An expression step is reported at its `::`, a type path segment at its name.
// RUN: { %kairo --type-check-only %s -I %S/inputs 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: reject.k:11:19: error [SC242E]: 'cache' is private to its file, so nothing in it is accessible here
// CHECK-DAG: reject.k:12:19: error [SC242E]: 'cache' is private to its file
// CHECK-DAG: reject.k:13:20: error [SC242E]: 'cache' is private to its file
// CHECK-DAG: reject.k:13:37: error [SC242E]: 'cache' is private to its file
// CHECK-DAG: reject.k:14:19: error [SC242E]: 'cache' is private to its file
// CHECK-DAG: reject.k:15:19: error [SC242E]: 'inside' is protected to its module, so nothing in it is accessible here
// CHECK-DAG: reject.k:16:20: error [SC242E]: 'inside' is protected to its module
// CHECK-DAG: reject.k:16:38: error [SC242E]: 'inside' is protected to its module
// CHECK-DAG: qb_src.k:1:13: note [SC242N]: 'cache' is declared private here
// CHECK-DAG: qm_src.k:1:13: note [SC242N]: 'inside' is declared protected here
// CHECK-DAG: fix-it:"{{.*}}qb_src.k":{1:1-1:5}:"pub"
