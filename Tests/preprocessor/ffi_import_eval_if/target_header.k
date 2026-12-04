// <emmintrin.h> #errors on every non-x86 target: under a `defined!(__SSE2__)`
// branch it is read only where the target defines the macro.
eval if defined!(__SSE2__) {
    ffi "c" import "emmintrin.h"
    fn lanes() -> i32 { return 2 }
} else {
    fn lanes() -> i32 { return 1 }
}

fn main() -> i32 { return lanes() }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-aarch64-linux-musl
// RUN: { %kairo %s --type-check-only --target aarch64-linux-musl 2>&1 || true; } | %FileCheck %s --allow-empty
// CHECK-NOT: {{error|warning}}
