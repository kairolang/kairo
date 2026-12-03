@set_global_allocator()
fn main() {}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: :1:22: error [S053E]: expected the allocator type: '@set_global_allocator(MyAllocator)'
