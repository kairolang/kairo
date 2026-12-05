// `m as M?` on a move-only M moves m into the nullable, as the implicit
// `var y: M? = m` does: a later use of m is SC052E, with the note naming
// the cast. A copyable C stays usable after `c as C?`, and a generic T
// is accepted as T -> T? (no bound needed). Into a slot of exactly the
// nullable the cast is redundant (SC031W), as `i as i32?` is.

class M {
    var v: i32 = 0
    fn M(self, v: i32) { self.v = v }
    @move fn M(self, other: Self) = default
}

class C {
    var v: i32 = 0
    fn C(self, v: i32) { self.v = v }
}

fn <T> wrap(x: T) -> T? {
    return x as T?
}

fn moved_then_used() -> i32 {
    var m = M(1)
    var om? = m as M?
    return m.v
}

fn copied_then_used() -> i32 {
    var c = C(2)
    var oc? = c as C?
    return c.v
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK: value_as_own_nullable_moves.k:19:12: warning [SC031W]: redundant cast: 'T' converts to 'T?' implicitly
// CHECK: value_as_own_nullable_moves.k:25:12: error [SC052E]: 'm' is used after being moved
// CHECK: value_as_own_nullable_moves.k:24:15: note [I900N]: 'm' was moved here, into the 'M?' of the cast
