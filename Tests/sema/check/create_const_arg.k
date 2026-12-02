// `@create T(args)` passes its arguments as a direct `T(args)` does, so a
// `const` argument follows the same rule: a COPY value is copied and stays
// readable, and a move-only value cannot be transferred out of a `const`
// binding into a by-value parameter (SC182E), at `@create` as at `W(m)`.

class Box {
    pub var v: i32
    fn Box(self, v: i32) { self.v = v }
}

class H {
    pub var v: i32
    fn H(self, b: Box) { self.v = b.v }
}

class M {
    pub var v: i32
    fn M(self, v: i32) { self.v = v }
    @move fn M(self, other: Self) = default
}

class W {
    pub var v: i32
    fn W(self, m: M) { self.v = m.v }
}

fn copies() -> i32 {
    const b = Box(1)
    var *p = @create H(b)
    var r = b.v + p->v
    @destroy p
    return r
}

fn moves() -> i32 {
    const m = M(2)
    var *p = @create W(m)
    var r = p->v
    @destroy p
    return r
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: create_const_arg.k:37:24: error [SC182E]: cannot copy a value of type 'M': it declares a move constructor and no copy constructor
// CHECK: note [I900N]: 'm' is const, so the transfer into a by-value parameter cannot move it, and moving is the only transfer its type has
