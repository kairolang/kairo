// An f80 is 16 bytes in memory, so there is no `atomic f80`. A target without the
// type refuses `f80` itself and checks nothing after it.
// REQUIRES: host-x86_64 && !host-windows

fn extended(p: *atomic f80) { }

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: invalid_type_f80.k:5:{{[0-9]+}}: error [SC508E]
