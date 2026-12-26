// The binder `*x` over atomic elements, or over an atomic field a declaration takes
// apart, points at an atomic: a plain pointer would read and write it as a plain i64.

fn plain(p: *i64) { }

fn shared(p: *atomic i64) { }

fn over_array(r: *[atomic i64; 3]) {
    for *x in *r {
        shared(x)
        plain(x)
    }
}

struct Pair {
    var a: atomic i64 = 1
    var b: i64        = 2
}

fn over_field(s: *Pair) {
    var {*a, *b} = *s
    shared(a)
    plain(b)
    plain(a)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: loop_pointer.k:11:{{[0-9]+}}: error [SC063E]
// CHECK: loop_pointer.k:24:{{[0-9]+}}: error [SC063E]
