fn main() {
    var a = @cxx::foo
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: :2:13: error [S098E]: expected 'new' or 'delete' after '@cxx::'
