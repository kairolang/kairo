// A record that holds an atomic moves and is never copied or assigned over a
// part of; an array of them is not copied, as no fixed array is.

class Stats { var hits: atomic i64 = 0 }

struct Row { var each: [atomic i32; 4] }

fn make() -> Stats {
    var s = Stats()
    return s
}

fn accepted() {
    var a            = make()
    var b            = a
    var all: [Stats] = []
    all.push(b)
}

fn copied(const s: Stats) {
    var t = s
}

fn row_copied(const r: Row) {
    var t = r
}

fn array_copied() {
    var a: [atomic i64; 4] = [0, 0, 0, 0]
    var b                  = a
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: no_copy.k:21:{{[0-9]+}}: error [SC182E]
// CHECK: its field 'hits' is atomic
// CHECK: no_copy.k:25:{{[0-9]+}}: error [SC182E]
// CHECK: its field 'each' is atomic
// CHECK: no_copy.k:30:{{[0-9]+}}: error [SC083E]
