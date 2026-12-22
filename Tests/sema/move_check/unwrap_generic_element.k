// A generic body moves no element out from behind a pointer: at an instance
// whose element cannot be copied the transfer is SC373E, as it is where the
// type is written out, with `unwrap!` or without. Copying instances are fine.

class Tracked {
    pub var id: i32
    pub fn Tracked(self, id: i32) { self.id = id }
    @move fn Tracked(self, other: Self) { self.id = other.id; other.id = 0 }
}

class <T> Pair {
    pub var slots: [T?; 2]
    pub fn Pair(self, @move a: T) { self.slots = [a, null] }
}

fn <T> bound(p: *Pair<T>) {
    var t = unwrap!(p->slots[0])
}

fn <T> returned(p: *Pair<T>) -> T {
    return unwrap!(p->slots[0])
}

fn <T> plain(p: *[T; 2]) {
    var t = (*p)[1]
}

fn main() -> i32 {
    var n = Pair<i32>(1)
    bound<i32>(&n)
    var r = returned<i32>(&n)
    var xs: [i32; 2] = [1, 2]
    plain<i32>(&xs)

    var h = Pair<Tracked>(Tracked(1))
    bound<Tracked>(&h)
    var m = returned<Tracked>(&h)
    var ys: [Tracked; 2] = [Tracked(2), Tracked(3)]
    plain<Tracked>(&ys)
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: unwrap_generic_element.k:{{[0-9]+}}:{{[0-9]+}}: error [SC373E]: cannot move a value of type 'Tracked' out of 'unwrap!(p->slots[0])' in 'bound<Tracked>': it is reached through a pointer or a reference
// CHECK-DAG: unwrap_generic_element.k:{{[0-9]+}}:{{[0-9]+}}: error [SC373E]: cannot move a value of type 'Tracked' out of 'unwrap!(p->slots[0])' in 'returned<Tracked>': it is reached through a pointer or a reference
// CHECK-DAG: unwrap_generic_element.k:{{[0-9]+}}:{{[0-9]+}}: error [SC373E]: cannot move a value of type 'Tracked' out of '(*p)[1]' in 'plain<Tracked>': it is reached through a pointer or a reference
