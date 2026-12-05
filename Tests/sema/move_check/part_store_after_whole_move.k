// A store into a field of a local moved as a whole uses the moved-from
// object (SC052E): only a whole new value makes the local usable again. The
// shapes are a store after the move, two stores (the first is the error),
// a move and a store on one path, and a store after a move on one path
// only. A class with a destructor, where the stored value would have to be
// released by the moved-from object.

class R {
    var id: i32 = 0
    fn R(self, id: i32) { self.id = id }
    @move fn R(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }
    fn op finally(self) { }
}

class Pair {
    var a: R
    var b: R
    fn Pair(self, x: i32, y: i32) {
        self.a = R(x)
        self.b = R(y)
    }
}

fn take(p: Pair) { }

fn one_field() {
    var p = Pair(1, 2)
    take(p)
    p.b = R(7)
}

fn both_fields() {
    var p = Pair(3, 4)
    take(p)
    p.a = R(8)
    p.b = R(7)
}

fn on_one_path(c: bool) {
    var p = Pair(5, 6)
    if c {
        take(p)
        p.b = R(7)
    }
}

fn after_maybe(c: bool) {
    var p = Pair(15, 16)
    if c {
        take(p)
    }

    p.b = R(7)
}

fn after_whole_store() {
    var p = Pair(1, 2)
    take(p)
    p = Pair(3, 4)
    p.b = R(7)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: part_store_after_whole_move.k:32:5: error [SC052E]: 'p' is used after being moved
// CHECK: part_store_after_whole_move.k:31:10: note [I900N]: 'p' was moved here, into a by-value parameter
// CHECK: part_store_after_whole_move.k:38:5: error [SC052E]: 'p' is used after being moved
// CHECK: part_store_after_whole_move.k:37:10: note [I900N]: 'p' was moved here, into a by-value parameter
// CHECK: part_store_after_whole_move.k:46:9: error [SC052E]: 'p' is used after being moved
// CHECK: part_store_after_whole_move.k:45:14: note [I900N]: 'p' was moved here, into a by-value parameter
// CHECK: part_store_after_whole_move.k:56:5: error [SC052E]: 'p' is used after being moved
// CHECK: part_store_after_whole_move.k:53:14: note [I900N]: 'p' was moved here, into a by-value parameter
