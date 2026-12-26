// The binder `*x` over atomic elements points at an atomic: a plain pointer would
// read and write the element without one.

fn plain(p: *i64) { }

fn shared(p: *atomic i64) { }

fn over_array(r: *[atomic i64; 3]) {
    for *x in *r {
        shared(x)
        plain(x)
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: loop_pointer.k:11:{{[0-9]+}}: error [SC063E]
