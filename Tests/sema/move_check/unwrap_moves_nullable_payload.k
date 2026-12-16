// `unwrap!(x)` of a nullable whose payload cannot be copied takes the payload
// out of `x`, as any transfer of `x` does: `x` is moved-from, so a later
// null test, read or unwrap! of it is SC052E, on a path where the move
// happened. Assigning `x` a whole new value makes it usable again. A `T?` of
// a type that copies is copied by it and stays usable, and so does one that is
// only read.

class Tracked {
    pub var id: i32
    pub fn Tracked(self, id: i32) { self.id = id }
    @move fn Tracked(self, other: Self) { self.id = other.id; other.id = 0 }
}

class Holder {
    pub var held: Tracked?
    pub fn Holder(self) { self.held = null }
}

fn take(t: Tracked) -> i32 { return t.id }
fn peek(const t: Tracked) -> i32 { return t.id }

fn unwrap_twice(x: Tracked?) -> i32 {
    var a = unwrap!(x)
    var b = unwrap!(x)
    return a.id + b.id
}

fn null_test_after(x: Tracked?) -> i32 {
    var a = unwrap!(x)
    if x == null { return 0 }
    return a.id
}

fn by_value_param(x: Tracked?) -> i32 {
    var n = take(unwrap!(x))
    return n + take(unwrap!(x))
}

fn hand_off(x: Tracked?) -> i32 {
    var a = std::move(unwrap!(x))
    return a.id + peek(unwrap!(x))
}

fn field_twice(h: Holder) -> i32 {
    var a = unwrap!(h.held)
    var b = unwrap!(h.held)
    return a.id + b.id
}

fn returns_after_move(x: Tracked?, c: bool) -> i32 {
    if c {
        var a = unwrap!(x)
        return a.id
    }

    var b = unwrap!(x)
    return b.id
}

fn on_the_other_path(x: Tracked?, c: bool) -> i32 {
    var n = 0
    if c {
        var a = unwrap!(x)
        n = a.id
    }

    return n + peek(unwrap!(x))
}

fn assigned_back() -> i32 {
    var x: Tracked? = Tracked(1)
    var a = unwrap!(x)
    x = Tracked(2)
    var b = unwrap!(x)
    return a.id + b.id
}

fn copies(n: i32?) -> i32 {
    var a = unwrap!(n)
    var b = unwrap!(n)
    return a + b
}

fn only_reads(x: Tracked?) -> i32 {
    return peek(unwrap!(x)) + peek(unwrap!(x)) + unwrap!(x).id
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: unwrap_moves_nullable_payload.k:24:21: error [SC052E]: 'x' is used after being moved
// CHECK: unwrap_moves_nullable_payload.k:30:8: error [SC052E]: 'x' is used after being moved
// CHECK: unwrap_moves_nullable_payload.k:36:29: error [SC052E]: 'x' is used after being moved
// CHECK: unwrap_moves_nullable_payload.k:41:32: error [SC052E]: 'x' is used after being moved
// CHECK: unwrap_moves_nullable_payload.k:46:21: error [SC052E]: 'h.held' is used after being moved
// CHECK: unwrap_moves_nullable_payload.k:67:29: error [SC052E]: 'x' is used after being moved
