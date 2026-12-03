// An initializer's fields are initialized in the order written, so a field
// written after one that moved a local meets the local moved-from: reading
// it, calling a method on it or moving it again is SC052E, for a struct
// literal, an anonymous initializer and a variant's payload, and for a part
// of a local as for the whole. A read written before the move is accepted,
// whatever order the fields are declared in. In a generic body the first
// of two transfers is a copy, which an instance that cannot copy refuses.

class Res {
    pub var id: i32 = 0
    fn Res(self) { }
    fn Res(self, id: i32) { self.id = id }
    @move fn Res(self, other: Self) { self.id = other.id; other.id = 0 }
    fn op finally(self) { }
    pub fn refill(self, id: i32) -> i32 { self.id = id; return id }
}

class Holder {
    pub var a: Res
    pub var k: i32 = 0
    fn Holder(self) { }
}

struct B { var a: Res; var n: i32 }
struct Two { var a: Res; var b: Res }
enum Held { Empty, Owned { a: Res, n: i32 } }
struct <T> Pair { var a: T; var b: T }

fn method_after_move() {
    var r = Res(1)
    var b = B { a: r, n: r.refill(2) }
}

fn read_after_move() {
    var r = Res(1)
    var b = B { a: r, n: r.id }
}

fn moved_twice() {
    var a = Res(1)
    var t = Two { a: a, b: a }
}

fn part_after_move() {
    var h = Holder()
    h.a = Res(1)
    var b = B { a: h.a, n: h.a.refill(2) }
}

fn variant_after_move() {
    var r = Res(1)
    var h = Held::Owned { a: r, n: r.refill(2) }
}

fn anonymous_after_move() {
    var r = Res(1)
    var b: B = { .a: r, .n: r.id }
}

fn written_last_declared_first() {
    var r = Res(1)
    var b = B { n: r.refill(2), a: r }
}

fn read_before_move() -> i32 {
    var r = Res(1)
    var b = B { n: r.id, a: r }
    var s = Res(2)
    var h = Held::Owned { n: s.id, a: s }
    return b.n
}

fn <T> dup(x: T) -> Pair<T> {
    return Pair<T> { a: x, b: x }
}

fn instances() {
    var p = dup(7)
    var q = dup(Res(3))
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: init_field_use_after_move.k:31:26: error [SC052E]: 'r' is used after being moved
// CHECK-NEXT: init_field_use_after_move.k:31:20: note [I900N]: 'r' was moved here, into the field 'a'
// CHECK: init_field_use_after_move.k:36:26: error [SC052E]: 'r' is used after being moved
// CHECK: init_field_use_after_move.k:41:28: error [SC052E]: 'a' is used after being moved
// CHECK-NEXT: init_field_use_after_move.k:41:22: note [I900N]: 'a' was moved here, into the field 'a'
// CHECK: init_field_use_after_move.k:47:28: error [SC052E]: 'h.a' is used after being moved
// CHECK: init_field_use_after_move.k:52:36: error [SC052E]: 'r' is used after being moved
// CHECK-NEXT: init_field_use_after_move.k:52:30: note [I900N]: 'r' was moved here, into the field 'a'
// CHECK: init_field_use_after_move.k:57:29: error [SC052E]: 'r' is used after being moved
// CHECK-NEXT: init_field_use_after_move.k:57:22: note [I900N]: 'r' was moved here, into a field
// CHECK: init_field_use_after_move.k:79:{{[0-9]+}}: error [SC052E]: 'x' is used after being moved in 'dup<Res>': 'Res' cannot be copied, so the transfer moves it
