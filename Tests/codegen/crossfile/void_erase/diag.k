import lib::*

fn use() -> i32 {
    var bad = log((), "x")
    var twin = __kairo_erased_log_0(3)
    return log(Marker {}, 1)
}

// --- lit wiring -----------------------------------------------------------
// Lookup and overload resolution in an importer see `log` and its written
// parameters only: the candidates are the two `log`s, and the twin's
// reserved name is undeclared. A zero-sized `Marker` is accepted for the
// `void` parameter.
//
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: diag.k:4:15: error [SC063E]: no matching overload for call to 'log'
// CHECK-NOT: __kairo_erased
// CHECK: diag.k:5:16: error [R020E]: use of undeclared identifier '__kairo_erased_log_0'
// CHECK-NOT: diag.k:6
