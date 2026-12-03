// 'const N: T' for a generic value parameter is an exact repair: the
// parameter is built as 'eval N: T', so Sema checks the file in the same run.
// RUN: { not %kairo %s --type-check-only 2>&1; } | %FileCheck %s

struct <const N: i32> Grid {
    var cells: i32 = N
}

fn main() -> i32 {
    var s: i32 = "text"
    var g = Grid<3>()
    return g.cells
}

// --- lit wiring -----------------------------------------------------------
// CHECK: repaired_const_generic_then_sema.k:5:9: error [S082E]: a generic value parameter is written 'eval N: T', not 'const N: T'
// CHECK-NEXT: fix-it:"{{.*}}repaired_const_generic_then_sema.k":{5:9-5:14}:"eval"
// CHECK-NEXT: repaired_const_generic_then_sema.k:10:18: error [SC028E]: cannot convert 'string' to 'i32'
// CHECK-NOT: {{error|warning}}
