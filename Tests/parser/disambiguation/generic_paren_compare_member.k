// A `<` after a member, a pointer member or a dereferenced member has no
// verdict and is read as generic arguments only on speculation. With
// parenthesized operands on both sides, `x.f < (1) || y > (2)` must stay
// two comparisons: a `(`-led argument of a speculative list must be a type,
// so `(1) || y` never stands as a value argument. A `(`-led value argument
// after a known generic name is in generic_paren_value_arg.k.

struct S {
    var n: i32
    var p: *i32
}

fn member_or(s: S, t: S) -> bool {
    return s.n < (1) || t.n > (2)
}

fn member_and(s: S, t: S) -> bool {
    return s.n < (1) && t.n > (2)
}

fn deref_member(s: S, t: S) -> bool {
    return *s.p < (1 as i32) || *t.p > ((2) as i32)
}

fn pointer_member(s: *S, t: *S) -> bool {
    return s->n < ((1) + 1) || t->n > (2)
}

fn nested(s: S, t: S) -> bool {
    return s.n < ((1 + 2) * 3) || (t.n > (2) && s.n < (4))
}

fn locals(a: i32, b: i32) -> bool {
    return a < (1) || b > (2)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
