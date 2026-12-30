// A written move takes a field of its source and then hands a field to what may
// write it with no `&` at the call: a C++ function that takes a reference, an
// operator of the field's own class, a loop that binds the elements. What the
// source holds in the end is ended, also where the operand was bound to a local
// ahead of the call because a later operand is a call.

ffi "c++" import "utility"

import std::io::println

var made:  [i32; 16] = [0; 16]
var ended: [i32; 16] = [0; 16]
var last:  i32       = 0

fn mk() -> i32 {
    last += 1
    made[last] += 1
    return last
}

/// An object 0 is none.
fn end(id: i32) {
    if id > 0 {
        ended[id] += 1
    }
}

@no_inline fn two() -> i32 {
    return 2
}

/// Each object made since the last row that did not end once.
fn row(const name: string) {
    var s: string = ""
    for var i: i32 = 1; i <= last; ++i {
        if ended[i] != made[i] {
            s += f" object {i} ended {ended[i]} times"
        }

        made[i]  = 0
        ended[i] = 0
    }

    last = 0
    if s.size() == 0 {
        s = " ok"
    }

    println(f"{name}:{s}")
}

class Swapped {
    pub var id: i32

    fn Swapped(self) {
        self.id = mk()
    }

    @move fn Swapped(self, other: Self) {
        self.id = other.id
        var old = cxx::std::exchange(self.id, mk())
    }

    fn op finally(self) {
        end(self.id)
    }
}

fn look_swapped(p: Swapped, k: i32) -> i32 {
    return p.id + k
}

class Filled {
    pub var id: i32

    fn Filled(self) {
        self.id = mk()
    }

    @move fn Filled(self, other: Self) {
        self.id = other.id
        var old = cxx::std::exchange(other.id, mk())
    }

    fn op finally(self) {
        end(self.id)
    }
}

fn look_filled(p: Filled, k: i32) -> i32 {
    return p.id + k
}

class Refilled {
    pub var id: i32

    fn Refilled(self) {
        self.id = mk()
    }

    @move fn Refilled(self, other: Self) {
        self.id  = other.id
        other.id = 0
        var old = cxx::std::exchange(other.id, mk())
    }

    fn op finally(self) {
        end(self.id)
    }
}

fn look_refilled(p: Refilled, k: i32) -> i32 {
    return p.id + k
}

class Num {
    pub var id: i32 = 0

    fn Num(self) { }

    fn op + (self, n: i32) -> i32 {
        self.id = mk()
        return n
    }
}

class Added {
    pub var num: Num

    fn Added(self) {
        self.num.id = mk()
    }

    @move fn Added(self, other: Self) {
        self.num = other.num
        var sum = other.num + 1
    }

    fn op finally(self) {
        end(self.num.id)
    }
}

fn look_added(p: Added, k: i32) -> i32 {
    return p.num.id + k
}

class Each {
    pub var ids: [i32; 2] = [0; 2]

    fn Each(self) {
        self.ids[0] = mk()
        self.ids[1] = mk()
    }

    @move fn Each(self, other: Self) {
        self.ids = other.ids
        for *x in other.ids {
            *x = mk()
        }
    }

    fn op finally(self) {
        end(self.ids[0])
        end(self.ids[1])
    }
}

fn look_each(p: Each, k: i32) -> i32 {
    return p.ids[0] + k
}

fn main() -> i32 {
    look_swapped(Swapped(), two())
    row("the taken field, by reference")
    look_filled(Filled(), two())
    row("the source, by reference")
    look_refilled(Refilled(), two())
    row("the source, after a reset")
    look_added(Added(), two())
    row("the source, by an operator")
    look_each(Each(), two())
    row("the source, by a loop")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: the taken field, by reference: ok
// CHECK: the source, by reference: ok
// CHECK: the source, after a reset: ok
// CHECK: the source, by an operator: ok
// CHECK: the source, by a loop: ok
