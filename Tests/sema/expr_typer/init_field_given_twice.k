// A struct literal and an anonymous initializer give each field at most
// once. The backend keeps the last of two initializers of one field and
// never runs the others, so a value moved into the first would be lost:
// the second is an error, with a note at the first. A variant's payload
// has the same rule under its own code (variant_init_err.k).

class Tok {
    pub var n: i32 = 0
    fn Tok(self) { }
    fn Tok(self, n: i32) { self.n = n }
    @move fn Tok(self, other: Self) { self.n = other.n; other.n = 0 }
    fn op finally(self) { }
}

struct S { var t: Tok }
struct P { var x: i32; var y: i32 }
struct <T> G { var v: T; var k: i32 }

fn named() {
    var a = Tok(1)
    var b = Tok(2)
    var s = S { t: a, t: b }
}

fn anonymous() {
    var a = Tok(1)
    var b = Tok(2)
    var s: S = { .t: a, .t: b }
}

fn plain() {
    var p = P { x: 1, y: 2, x: 3 }
}

fn <T> generic(v: T) -> G<T> {
    return G<T> { k: 1, v: v, k: 2 }
}

fn once() -> i32 {
    var p = P { y: 2, x: 1 }
    var q: P = { .x: 3, .y: 4 }
    return p.x + q.y
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: init_field_given_twice.k:22:23: error [SC001E]: field 't' of 'S' is given twice
// CHECK-NEXT: init_field_given_twice.k:22:17: note [SC001N]: first given here
// CHECK: init_field_given_twice.k:28:{{[0-9]+}}: error [SC001E]: field 't' of 'S' is given twice
// CHECK-NEXT: init_field_given_twice.k:28:{{[0-9]+}}: note [SC001N]: first given here
// CHECK: init_field_given_twice.k:32:29: error [SC001E]: field 'x' of 'P' is given twice
// CHECK-NEXT: init_field_given_twice.k:32:17: note [SC001N]: first given here
// CHECK: init_field_given_twice.k:36:31: error [SC001E]: field 'k' of 'G' is given twice
// CHECK-NEXT: init_field_given_twice.k:36:19: note [SC001N]: first given here
