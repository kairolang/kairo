// Control for not_loaded.k: without @unchecked an untaken import that names
// something in the module still loads it, so bad.k is checked.

eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    import bad::{bad}
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -I %S/inputs --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: bad.k:4:12: error [SC028E]: cannot convert 'string' to 'i32'
