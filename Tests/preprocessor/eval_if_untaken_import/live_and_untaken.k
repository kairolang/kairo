// A module imported in a live branch and in an untaken one is loaded and
// checked once, through the live import; the untaken one only resolves to
// the same file.

import good

eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    import good as again
}

fn main() -> i32 {
    return good::ok() - 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s -I %S/inputs --type-check-only --print-imports 2>&1 \
// RUN:   | %FileCheck %s --implicit-check-not="error ["
// CHECK: [plain] good -> fid [[GOOD:[0-9]+]]
// CHECK-NEXT: [plain, untaken] good as again resolves to fid [[GOOD]]
// CHECK: fid [[GOOD]]: 0 edge(s)
