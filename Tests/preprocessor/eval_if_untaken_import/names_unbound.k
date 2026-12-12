// An import in an untaken `eval if` branch that lists names binds none of
// them, braced or as a path into the module: outside the branch each name
// is undeclared. The names are still checked against the module
// (missing_name.k). --print-imports keeps the edge, marked untaken. With
// the name defined the branch is taken and both names are bound.

eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    import good::{ok as braced}
    import good::ok
}

fn main() -> i32 {
    return braced() + ok() - 2
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -I %S/inputs --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: names_unbound.k:13:12: error [R020E]: use of undeclared identifier 'braced'
// CHECK-DAG: names_unbound.k:13:23: error [R020E]: use of undeclared identifier 'ok'
// RUN: { %kairo %s -I %S/inputs --type-check-only --print-imports 2>&1 || true; } \
// RUN:   | %FileCheck %s --check-prefix=EDGES
// EDGES: [selective, untaken] good -> fid [[GOOD:[0-9]+]]
// EDGES-NEXT: [plain, untaken] good::ok -> fid [[GOOD]]
// RUN: %kairo %s -I %S/inputs --type-check-only -D __KAIRO_TEST_NO_SUCH_MACRO__ 2>&1 \
// RUN:   | %FileCheck %s --check-prefix=TAKEN --allow-empty
// TAKEN-NOT: error [
