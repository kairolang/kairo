// The names an import in an untaken `eval if` branch lists must be in its
// module, braced or as a path into it.

eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    import good::{no_such_name}
    import good::no_such_path_name
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -I %S/inputs --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: missing_name.k:5:19: error [R015E]: 'no_such_name' is not declared in module 'good'
// CHECK-DAG: missing_name.k:6:18: error [R015E]: 'no_such_path_name' is not declared in module 'good'
