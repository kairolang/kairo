// `@handler(oom)`, `@handler(crash)` and `@handler(signal)` each bind the
// free function under them, with the signature of the kind named.

@handler(oom)
fn on_oom(size: usize, align: usize) -> bool { return false }

@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! { while true { } }

@handler(signal)
fn on_signal(msg: *const u8, len: usize, signal: i32) -> ! { while true { } }

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; echo done; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: done
