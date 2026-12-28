// A read of an atomic is no part of a const or a pure function: another thread
// may write it between two calls. It counts at any step of a chain.

struct S { var v: i64 = 0 }

struct H { var n: atomic i64 = 0; var p: atomic *S }

fn named(x: i64) const -> i64 {
    var n: atomic i64 = 0
    return n + x
}

@pure fn target(p: *atomic i64) -> i64 {
    return *p
}

@pure fn field(h: *H) -> i64 {
    return h->n
}

@pure fn middle(h: *H) -> i64 {
    return h->p->v
}

@pure fn element(a: *[atomic i64; 2]) -> i64 {
    return (*a)[0]
}

struct P { var a: atomic i64 = 0; var b: i64 = 0 }

@pure fn bound(s: *P) -> i64 {
    match *s {
        case P(const a, _) {
            return a
        }
    }
}

@pure fn tested(s: *P) -> i64 {
    match *s {
        case P(1, _) {
            return 1
        } default {
            return 0
        }
    }
}

@pure fn unread(s: *P) -> i64 {
    match *s {
        case P(_, const b) {
            return b
        }
    }
}

@pure fn looped(a: *[atomic i64; 2]) -> i64 {
    var n: i64 = 0
    for const x in *a {
        n += x
    }

    return n
}

@pure fn taken(s: *P) -> i64 {
    var {a} = *s
    return a
}

@pure fn counted(a: *[atomic i64; 2]) -> i64 {
    var n: i64 = 0
    for _ in *a {
        n += 1
    }

    return n
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: purity_promise.k:10:{{[0-9]+}}: error [SC200E]
// CHECK: so it cannot read the atomic 'n'
// CHECK: purity_promise.k:14:{{[0-9]+}}: error [SC200E]
// CHECK: so it cannot read atomic memory through a pointer
// CHECK: purity_promise.k:18:{{[0-9]+}}: error [SC200E]
// CHECK: so it cannot read the atomic field 'n'
// CHECK: purity_promise.k:22:{{[0-9]+}}: error [SC200E]
// CHECK: so it cannot read the atomic field 'p'
// CHECK: purity_promise.k:26:{{[0-9]+}}: error [SC200E]
// CHECK: so it cannot read an atomic array element
// CHECK: purity_promise.k:33:{{[0-9]+}}: error [SC200E]
// CHECK: so it cannot read the atomic field 'a'
// CHECK: purity_promise.k:41:{{[0-9]+}}: error [SC200E]
// CHECK: so it cannot read the atomic field 'a'
// CHECK: purity_promise.k:59:{{[0-9]+}}: error [SC200E]
// CHECK: so it cannot read an atomic array element
// CHECK: purity_promise.k:67:{{[0-9]+}}: error [SC200E]
// CHECK: so it cannot read the atomic field 'a'
// CHECK: purity_promise.k:67:{{[0-9]+}}: error [SC373E]
