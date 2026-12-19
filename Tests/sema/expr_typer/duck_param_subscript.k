// A `: type` parameter has no members to ask, so `a[i]` on it is the
// instance's `op []`, spelled as written and checked per instance, as its
// other operators are: it is not SC103E "has no subscript operator".
// A read, a write, a compound write, an open range, a copy of the parameter
// and a subscript of a subscript are all accepted at the definition.

fn <T: type> read(a: T, i: usize) -> i32 {
    return a[i]
}

fn <T: type> write(a: T, i: usize, v: i32) {
    a[i] = v
}

fn <T: type> bump(a: T, i: usize) {
    a[i] += 1
}

fn <T: type> tail(a: T) -> i32 {
    const s = a[1..]
    return s[0]
}

fn <T: type> copied(a: T) -> i32 {
    var b = a
    return b[0]
}

fn <T: type> nested(a: T) -> i32 {
    return a[0][1]
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo -fduck-generics %s --type-check-only --error-format=basic 2>&1 || true; } | %FileCheck %s --allow-empty
// CHECK-NOT: error [
