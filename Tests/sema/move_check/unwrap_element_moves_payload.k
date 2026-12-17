// `unwrap!(xs[i])` of an element whose payload cannot be copied reads the
// element where it is: handing the payload over is a move out of the element,
// and out of an element reached through a pointer that is SC373E, as for
// `var t = p->held`. Reads of the payload are fine, and an element whose
// payload copies is copied as before.

class Tracked {
    pub var id: i32
    pub fn Tracked(self, id: i32) { self.id = id }
    @move fn Tracked(self, other: Self) { self.id = other.id; other.id = 0 }
}

class Bag {
    pub var slots: [Tracked?; 2]
    pub fn Bag(self) { self.slots = [Tracked(1), Tracked(2)] }
}

fn peek(const t: Tracked) -> i32 { return t.id }
fn take(t: Tracked) -> i32 { return t.id }

fn reads_through_pointer(p: *Bag) -> i32 {
    return peek(unwrap!(p->slots[1])) + unwrap!(p->slots[0]).id
}

fn writes_through_pointer(p: *Bag) {
    unwrap!(p->slots[0]).id = 5
}

fn reads_local_element() -> i32 {
    var a: [Tracked?; 2] = [Tracked(3), Tracked(4)]
    return peek(unwrap!(a[1])) + unwrap!(a[0]).id
}

fn moves_through_pointer(p: *Bag) -> i32 {
    return take(unwrap!(p->slots[1]))
}

fn binds_through_pointer(p: *Bag) -> i32 {
    var t = unwrap!(p->slots[1])
    return t.id
}

fn copies() -> i32 {
    var xs: [i32?; 2] = [1, 2]
    var a = unwrap!(xs[1])
    var b = unwrap!(xs[1])
    return a + b
}

fn main() -> i32 { return 0 }

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only --error-format=basic 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: unwrap_element_moves_payload.k:35:17: error [SC373E]: cannot move a value of type 'Tracked' out of 'unwrap!(p->slots[1])': it is reached through a pointer or a reference
// CHECK: unwrap_element_moves_payload.k:39:13: error [SC373E]: cannot move a value of type 'Tracked' out of 'unwrap!(p->slots[1])': it is reached through a pointer or a reference
