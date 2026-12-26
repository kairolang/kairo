// An atomic is as wide as the target's lock-free operations allow, asked of the
// target's name and of no backend.

fn narrow(p: *atomic i32) { }

fn wide(p: *atomic i64) { }

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only --target riscv32-unknown-linux-musl %s 2>&1 || true; } \
// RUN:   | %FileCheck %s --implicit-check-not='error ['
// RUN: %kairo --type-check-only %s
// CHECK: target_width.k:6:{{[0-9]+}}: error [SC509E]: 'atomic i64' is 8 bytes;
// CHECK-SAME: riscv32-unknown-linux-musl has no lock-free atomic of that size
