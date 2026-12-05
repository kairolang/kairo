// XFAIL: *
// Waiting on: a member call that an instance can reach only through the
// receiver's `@implicit op as` (`.get(i)` on a `[T]` is the view's) is
// spelled as the receiver's own member, which the instance does not have.
// When it XPASSes, drop the XFAIL line; the run below is the real assertion.
//
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s

import std::io

class Holder {
    pub var items: [u32]
}

fn <N: type> second(n: unsafe *N) -> u32 {
    // Typed: a null test on an instance-typed local narrows nothing.
    var p: *const u32? = n->items.get(1)
    if p == &null {
        return 0
    }

    return *unwrap!(p)
}

fn main() -> i32 {
    var h = Holder()
    h.items.push(5)
    h.items.push(8)
    io::println(f"second {second(unsafe &h)}")
    return 0
}

// CHECK: second 8
