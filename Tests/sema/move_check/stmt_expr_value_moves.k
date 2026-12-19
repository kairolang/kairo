// The last expression of a statement expression is its value, copied out of
// the block: a move-only value has no copy. A local or by-value parameter
// moves into the value, as an `if` arm does, so a later read is SC052E; an
// assignment as the last expression yields the place it stored into. A
// field, or a const parameter, cannot be moved from, and the type has no
// copy: SC182E. A statement expression that is a whole statement yields
// nothing, so nothing moves.

class Box {
    pub var v: i32
    fn Box(self, v: i32) {
        self.v = v
    }

    @move
    fn Box(self, other: Self) = default
}

class Holder {
    pub var b: Box
    fn Holder(self) {
        self.b = Box(1)
    }
}

fn read_after() -> i32 {
    var a = Box(1)
    var r = ({ var k = 1; a })
    return r.v + a.v
}

fn field_tail(h: Holder) -> i32 {
    var r = ({ var k = 1; h.b })
    return r.v
}

fn const_tail(const c: Box) -> i32 {
    var r = ({ var k = 1; c })
    return r.v
}

fn field_assign_tail(h: Holder) -> i32 {
    var r = ({ var k = 1; h.b = Box(2); })
    return r.v
}

fn ok_outer() -> i32 {
    var b = Box(2)
    var r = ({ var k = 1; b })
    return r.v
}

fn ok_inner() -> i32 {
    var r = ({ var t = Box(3); t })
    return r.v
}

fn ok_param(x: Box) -> i32 {
    var r = ({ var k = 1; x })
    return r.v
}

fn ok_assign() -> i32 {
    var b = Box(4)
    var m = b
    var r = ({ var k = 1; b = Box(5); })
    return r.v + m.v
}

fn ok_discarded() -> i32 {
    var b = Box(6)
    ({ var k = 1; b })
    return b.v
}

fn ok_if_assign(c: bool) -> i32 {
    var a = Box(1)
    var b = Box(2)
    var m = a
    var n = b
    var r = if (c) => (a = Box(3)) else => (b = Box(4))
    return r.v + m.v + n.v
}

fn <T> through(x: T) -> T {
    return ({ var k = 1; x })
}

fn <T> either(c: bool, a: T, b: T) -> T {
    return if (c) => (a) else => b
}

fn ok_generic() -> i32 {
    var t = through(Box(7))
    var u = either(true, Box(8), Box(9))
    return t.v + u.v
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK:      stmt_expr_value_moves.k:29:{{[0-9]+}}: error [SC052E]: 'a' is used after being moved
// CHECK-NEXT: stmt_expr_value_moves.k:28:{{[0-9]+}}: note [I900N]: 'a' was moved here, into the value of the statement expression
// CHECK:      stmt_expr_value_moves.k:33:{{[0-9]+}}: error [SC182E]: cannot copy a value of type 'Box'
// CHECK-NEXT: stmt_expr_value_moves.k:33:{{[0-9]+}}: note [I900N]: a statement expression copies this last expression into its value, and moving out of it would leave the place moved-from
// CHECK:      stmt_expr_value_moves.k:38:{{[0-9]+}}: error [SC182E]: cannot copy a value of type 'Box'
// CHECK-NEXT: stmt_expr_value_moves.k:38:{{[0-9]+}}: note [I900N]: {{.*}}'c' is const{{.*}}
// CHECK:      stmt_expr_value_moves.k:43:{{[0-9]+}}: error [SC182E]: cannot copy a value of type 'Box'
// CHECK-NEXT: stmt_expr_value_moves.k:43:{{[0-9]+}}: note [I900N]: a statement expression copies this last expression into its value, and moving out of it would leave the place moved-from
