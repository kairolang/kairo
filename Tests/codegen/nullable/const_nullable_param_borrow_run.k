// A `const` parameter of type `T?` whose payload cannot be copied is a
// reference to the caller's nullable for the whole call, as a `const T` of
// that payload is (functions-parameter-modes.mdx, How `x: T` is passed):
// passing a present or a null one neither copies nor moves it, and the
// caller reads it afterwards. Covered: a plain callee, a generic callee
// whose `const` parameter does not depend on its parameter, a generic
// payload `T?`, a `const` field read through `const self`, and a `fn` value
// of the plain callee. `Tracked` cannot be copied and counts its moves and
// drops.

import std::io::println

var moves = 0
var drops = 0

class Tracked {
    pub var id: i32
    pub fn Tracked(self, id: i32) {
        self.id = id
    }

    @move fn Tracked(self, other: Self) {
        self.id  = other.id
        other.id = 0
        moves += 1
    }

    fn op finally(self) {
        drops += 1
    }
}

class Holder {
    pub var t: Tracked? = null
    fn Holder(self) { }
    fn peek(const self) -> i32 {
        return has(self.t)
    }
}

fn has(const p: Tracked?) -> i32 {
    if p? {
        return p.id
    }

    return -1
}

fn <T> glen(const p: Tracked?, x: T) -> i32 {
    return if (p?) => (1) else => (0)
}

fn <T> present(const p: T?) -> i32 {
    return if (p?) => (1) else => (0)
}

fn call_it(g: fn(Tracked?) -> i32) -> i32 {
    return g(Tracked(9))
}

fn main() -> i32 {
    var x:    Tracked? = Tracked(7)
    var none: Tracked? = null
    moves = 0
    drops = 0
    // CHECK: 7 7 -1 1 0 1 0 moves=0 drops=0
    println(
        f"{has(x)} {has(x)} {has(none)} {glen(x, 1)} {glen(none, 2)} {present(x)} {present(none)} moves={moves} drops={drops}",
    )

    // CHECK-NEXT: after 7
    if x? {
        println(f"after {x.id}")
    }

    var h = Holder()
    h.t   = Tracked(3)
    moves = 0
    // CHECK-NEXT: held 3 moves=0
    println(f"held {h.peek()} moves={moves}")
    // CHECK-NEXT: fn value 9
    println(f"fn value {call_it(has)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
