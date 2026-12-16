// `unwrap!(x).f` is `x`'s own storage, as `x.f` is when `x` is no nullable: a
// method that moves out of its receiver, and a transfer of a field, leave that
// part of `x` moved-from, so a later read of it is SC052E. Another part stays
// readable, and an assignment to the part makes it usable again.

class Tracked {
    pub var id: i32
    pub fn Tracked(self, id: i32) {
        self.id = id
    }

    @move fn Tracked(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }
}

class Pair {
    pub var a: Tracked
    pub var b: Tracked

    pub fn Pair(self) {
        self.a = Tracked(1)
        self.b = Tracked(2)
    }

    pub fn take(self) -> Tracked {
        var t = self.a
        return t
    }

    pub fn peek(const self) -> i32 {
        return self.b.id
    }
}

fn peek(const t: Tracked) -> i32 {
    return t.id
}

fn receiver_twice(x: Pair?) -> i32 {
    var n = unwrap!(x).take()
    return n.id + unwrap!(x).take().id
}

fn receiver_then_whole(x: Pair?) -> i32 {
    var n = unwrap!(x).take()
    var p = unwrap!(x)
    return n.id + p.peek()
}

fn field_twice(x: Pair?) -> i32 {
    var n = unwrap!(x).a
    return n.id + peek(unwrap!(x).a)
}

fn other_part(x: Pair?) -> i32 {
    var n = unwrap!(x).take()
    var m = unwrap!(x).b
    return n.id + m.id
}

fn stored_back(x: Pair?) -> i32 {
    var n = unwrap!(x).take()
    unwrap!(x).a = Tracked(3)
    return n.id + unwrap!(x).take().id
}

fn only_reads(x: Pair?) -> i32 {
    return unwrap!(x).peek() + unwrap!(x).peek() + peek(unwrap!(x).a)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: unwrap_receiver_moves_payload.k:43:27: error [SC052E]: 'x' is used after its part 'x.a' was moved
// CHECK: unwrap_receiver_moves_payload.k:48:21: error [SC052E]: 'x' is used after its part 'x.a' was moved
// CHECK: unwrap_receiver_moves_payload.k:54:32: error [SC052E]: 'x.a' is used after being moved
