fn main() {
    var a = @create<i32>
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only || true; } | %FileCheck %s
// CHECK: :2:13: error [S103E]: expected '(' after '@create<...>'
