// A `T?` whose payload cannot be copied moves when it is transferred, as its
// `T` does, so a later use of the source is SC052E: after initializing a
// variable from it, after passing it by value, after assigning it and after
// capturing it by value. A `T?` of a type that copies is copied and stays
// usable.

class Tracked {
    pub var id: i32
    pub fn Tracked(self, id: i32) { self.id = id }
    @move fn Tracked(self, other: Self) { self.id = other.id; other.id = 0 }
}

fn take(t: Tracked?) -> i32 { return 0 }
fn count(n: i32?) -> i32 { return 0 }

fn after_init(r: Tracked?) -> i32 {
    var a: Tracked? = r
    return take(r)
}

fn after_pass(r: Tracked?) -> i32 {
    take(r)
    return take(r)
}

fn after_assign(r: Tracked?) -> i32 {
    var b: Tracked? = null
    b = r
    return take(r)
}

fn after_capture(r: Tracked?) -> i32 {
    var f = fn () |r| -> i32 { return 0 }
    return take(r)
}

fn copies(n: i32?) -> i32 {
    var m: i32? = n
    return count(n)
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: nullable_move_only_moved.k:18:17: error [SC052E]: 'r' is used after being moved
// CHECK: nullable_move_only_moved.k:23:17: error [SC052E]: 'r' is used after being moved
// CHECK: nullable_move_only_moved.k:29:17: error [SC052E]: 'r' is used after being moved
// CHECK: nullable_move_only_moved.k:34:17: error [SC052E]: 'r' is used after being moved
