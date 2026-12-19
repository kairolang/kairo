// An explicit operator call on a bounded parameter looks the operator up
// in the bound's requirements and nowhere else: a bound that does not
// require it, and a parameter with no bound, are still "no such operator".

interface ReadOnly {
    fn op [] (const self, i: usize) -> i32
}

interface Plus {
    fn op + (const self, o: i32) -> i32
}

fn <S impl ReadOnly> bad_set(s: *S, v: i32) {
    s->op []=(1, v)
}

fn <S impl ReadOnly> bad_add(s: *const S) -> i32 {
    return s->op +(1)
}

fn <P impl Plus> bad_read(p: *const P) -> i32 {
    return p->op [](0)
}

fn <P impl Plus> ok_add(p: *const P) -> i32 {
    return p->op +(1)
}

fn <S impl ReadOnly> ok_read(s: *const S) -> i32 {
    return s->op [](0)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
// CHECK: explicit_op_bound_errors.k:14:5: error [SC102E]: no such operator on 'S'
// CHECK: explicit_op_bound_errors.k:18:12: error [SC102E]: no such operator on 'S'
// CHECK: explicit_op_bound_errors.k:22:12: error [SC102E]: no such operator on 'P'
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --check-prefix=COUNT
// COUNT-COUNT-3: error [
// COUNT-NOT: error [
