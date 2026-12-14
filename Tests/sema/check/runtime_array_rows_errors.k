// Rows of a run-time length (`[[T; n]; m]`) are lowered as a local only, and
// have no slice view: a method other than `size()`, a range of rows, rows
// copied out, rows as a parameter, a static, three levels, and `sizeof` of
// the type form are errors.
@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn rows(m: usize, n: usize, const a: [[i32; n]; m]) { }

static g: [[i32; len_of(2)]; len_of(2)]

fn main() -> i32 {
    var n = len_of(3)
    var a: [[i32; n]; 2]
    var r = a[0]
    var c = a.is_empty()
    var d: [[[i32; n]; n]; n]
    var e = sizeof [[i32; n]; 2]
    const f = a[0..1]
    var k = a.size() + a[1].size()
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: runtime_array_rows_errors.k:10:38: error [SC116E]: an array whose length is a run-time value is not yet supported
// CHECK-DAG: runtime_array_rows_errors.k:12:11: error [SC116E]: an array whose length is a run-time value is not yet supported
// CHECK-DAG: runtime_array_rows_errors.k:17:13: error [SC083E]: '[i32; runtime]' is not copyable
// CHECK-DAG: runtime_array_rows_errors.k:18:14: error [SC116E]: a method other than 'size()' on an array of runtime arrays is not yet supported
// CHECK-DAG: runtime_array_rows_errors.k:19:12: error [SC116E]: an array whose length is a run-time value is not yet supported
// CHECK-DAG: runtime_array_rows_errors.k:20:20: error [SC116E]: 'sizeof' of an array type whose rows have a run-time length is not yet supported
// CHECK-DAG: runtime_array_rows_errors.k:21:15: error [SC116E]: a range of an array of runtime arrays is not yet supported
