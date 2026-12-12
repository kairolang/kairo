// A member call in a `: type` body that only the receiver's `@implicit op
// as` result has: each `[T]` call below is the view's member, an extension
// one (get, first, last) or the view's own (swap, get_mut), reached through
// a field, a pointer and a const pointer.
//
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s

import std::io

class Holder {
    pub var items: [u32]
}

// The body's own parameter is named as the vector's is.
fn <T: type> ends(n: unsafe *T) -> u32 {
    // Typed: a null test on an instance-typed local narrows nothing.
    var f: *const u32? = n->items.first()
    var l: *const u32? = n->items.last()
    return *unwrap!(f) * 10 + *unwrap!(l)
}

fn <N: type> at(n: unsafe *N, i: usize) -> u32 {
    var p: *const u32? = n->items.get(i)
    if p == &null {
        return 0
    }

    return *unwrap!(p)
}

// Members of the mutable view only.
fn <N: type> shuffle(n: unsafe *N) {
    n->items.swap(0, 2)
    var p: *u32? = n->items.get_mut(1)
    *unwrap!(p) += 10
}

// The receiver is the vector itself, by pointer.
fn <V: type> second_of(v: unsafe *V) -> u32 {
    var p: *const u32? = v->get(1)
    return *unwrap!(p)
}

// A const receiver converts through the `const self` conversion only.
fn <V: type> last_of(v: unsafe *const V) -> u32 {
    var p: *const u32? = v->last()
    return *unwrap!(p)
}

fn main() -> i32 {
    var h = Holder()
    h.items.push(1)
    h.items.push(2)
    h.items.push(3)
    io::println(f"ends {ends(unsafe &h)}")
    io::println(f"at {at(unsafe &h, 1)} {at(unsafe &h, 7)}")
    shuffle(unsafe &h)
    io::println(
        f"shuffled {at(unsafe &h, 0)} {at(unsafe &h, 1)} {at(unsafe &h, 2)}",
    )

    io::println(f"second {second_of(unsafe &h.items)}")
    io::println(f"last {last_of(unsafe &h.items)}")
    return 0
}

// CHECK: ends 13
// CHECK-NEXT: at 2 0
// CHECK-NEXT: shuffled 3 12 1
// CHECK-NEXT: second 12
// CHECK-NEXT: last 1
