// An atomic is as wide as the target's lock-free operations allow, asked of the
// target's name and of no backend.

fn narrow(p: *atomic i32) { }

fn wide(p: *atomic i64) { }

struct Counter { var n: atomic u64 }

@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt \
// RUN:   --no-default-libs --target riscv32-unknown-linux-musl %s 2>&1 || true; } \
// RUN:   | %FileCheck %s --check-prefixes=CHECK,RV32 --implicit-check-not='error ['
// RUN: { %kairo --type-check-only --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt \
// RUN:   --no-default-libs --target thumbv7m-none-eabi %s 2>&1 || true; } \
// RUN:   | %FileCheck %s --check-prefixes=CHECK,V7M --implicit-check-not='error ['
// RUN: %kairo --type-check-only %s
// CHECK: target_width.k:6:{{[0-9]+}}: error [SC509E]: 'atomic i64' is 8 bytes;
// RV32-SAME: riscv32-unknown-linux-musl has no lock-free atomic of that size
// V7M-SAME: thumbv7m{{.*}} has no lock-free atomic of that size
// CHECK: target_width.k:8:{{[0-9]+}}: error [SC509E]: 'atomic u64' is 8 bytes;
