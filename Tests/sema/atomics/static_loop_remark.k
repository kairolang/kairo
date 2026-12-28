// Counting in a local and storing after the loop is no advice for an atomic
// static, which other threads read while the loop runs.

static hits:  atomic i64 = 0
static total: i64        = 0

fn atomic_one(n: i32) {
    for var i: i32 = 0; i < n; ++i {
        hits += 1
    }
}

fn plain_one(n: i32) {
    for var i: i32 = 0; i < n; ++i {
        total += 1
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not='{{remark|error}} ['
// CHECK: static_loop_remark.k:15:9: remark [OPT004R]: this loop writes the static 'total'
