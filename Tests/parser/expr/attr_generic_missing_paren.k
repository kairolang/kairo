fn main() {
    var a = @create<i32>
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: :2:13: error [S103E]: expected '(' after '@create<...>'
