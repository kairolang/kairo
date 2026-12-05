// A list literal compared with a fixed array takes the array's type, on
// either side of `==` / `!=`, so its length must be the array's: a literal
// of another length is SC079E, never a comparison that is just false.

fn longer(const a: [i32; 2]) -> bool {
    return a == [1, 2, 3]
}

fn shorter(const a: [i32; 2]) -> bool {
    return [1] != a
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck --input-file=%t.out %s
// RUN: grep -c "error \[" %t.out | %FileCheck %s --check-prefix=COUNT
// CHECK-DAG: array_literal_compare_extent_errors.k:6:17: error [SC079E]: array literal has 3 element(s), but '[i32; 2]' needs 2
// CHECK-DAG: array_literal_compare_extent_errors.k:10:12: error [SC079E]: array literal has 1 element(s), but '[i32; 2]' needs 2
// COUNT: 2
