// `offsetof` of a type parameter's field has no answer: no bound can
// promise a field, and a generic body is checked once, not per instance.
// SC460E names the parameter, with a note at its declaration.

fn <T> unbounded() -> usize {
    return offsetof T.x
}

fn <T: struct> kind_bound() -> usize {
    return offsetof(T.x.y)
}

struct P { var x: u32 }

fn concrete() -> usize {
    return offsetof P.x
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG-DAG: offsetof_type_param.k:6:21: error [SC460E]: 'offsetof' needs a concrete type; 'T' is a type parameter
// DIAG-DAG: offsetof_type_param.k:10:21: error [SC460E]: 'offsetof' needs a concrete type; 'T' is a type parameter
// DIAG-DAG: offsetof_type_param.k:5:{{[0-9]+}}: note [I900N]: 'T' is declared here
// DIAG-DAG: offsetof_type_param.k:9:{{[0-9]+}}: note [I900N]: 'T' is declared here
// DIAG-NOT: offsetof_type_param.k:16:
// DIAG-NOT: R051E
