fn main() {
    var a = @create(1, 2
}

@global_allocator(Foo

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: :2:20: error [S102E]: expected ')' to close attribute argument list
// CHECK: :5:18: error [S102E]: expected ')' to close '@global_allocator('
