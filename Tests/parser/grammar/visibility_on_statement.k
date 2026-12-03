pub @inline {
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: :1:1: error [S099E]: a visibility modifier cannot be applied to a statement
