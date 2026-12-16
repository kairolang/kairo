// A computed count of a repeat literal is checked against the declared length
// as a written one is.
eval fn three() -> usize {
    return 3
}

fn main() -> i32 {
    var a: [u8; 4] = [1; three()]
    var b: [u8; 4] = [1; sizeof i64]
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: repeat_count_computed_errors.k:8:22: error [SC079E]: array literal has 3 element(s), but '[u8; 4]' needs 4
// CHECK: repeat_count_computed_errors.k:9:22: error [SC079E]: array literal has 8 element(s), but '[u8; 4]' needs 4
