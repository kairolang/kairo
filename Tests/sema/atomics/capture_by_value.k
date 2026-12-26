// A closure shares an atomic by pointer. A copy would be an atomic of its own,
// and each closure would count in it alone.

fn accepted() {
    var n:   atomic i64 = 0
    var up              = fn () |*n| { *n = 1 }
    var look            = fn () |const *n| -> i64 { return *n }
    var now             = n
    var kept            = fn () |now| -> i64 { return now }
}

fn by_name() {
    var n: atomic i64 = 0
    var f             = fn () |n| -> i64 { return n }
}

fn by_row() {
    var row: [atomic i64; 2] = [0, 0]
    var f                    = fn () |row| -> i64 { return row[0] }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: capture_by_value.k:14:{{[0-9]+}}: error [SC512E]
// CHECK: note [{{.*}}]: 'n' is declared here, outside the closure
// CHECK: capture_by_value.k:19:{{[0-9]+}}: error [SC083E]
