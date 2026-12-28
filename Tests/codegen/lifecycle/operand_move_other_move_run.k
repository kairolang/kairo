// A written move gives its field what a function named 'move' answers, which is
// not what the source holds. The class is asked about ahead of its bodies, so
// the function's name is not bound then. The source still holds its value, so
// what the call passed ends, also where the operand was bound to a local ahead
// of the call because a later operand is a call.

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

class Other {
    static fn move(n: i32) -> i32 {
        return mk()
    }
}

eval if is_trivially_destructible!(Early) {
    fn trivial() -> string {
        return "trivial"
    }
} else {
    fn trivial() -> string {
        return "not trivial"
    }
}

class Early {
    pub var id: i32
    pub var n:  i32 = 0

    fn Early(self) {
        self.id = mk()
    }

    @move fn Early(self, other: Self) {
        self.id = Other::move(other.id)
    }

    fn op finally(self) {
        end(self.id)
    }
}

fn look_early(p: Early, k: i32) -> i32 {
    return p.id + k
}

fn take_early(p: Early, k: i32) -> i32 {
    return look_early(p, two()) + k
}

fn main() -> i32 {
    println(trivial())
    look_early(Early(), two())
    row("read")
    take_early(Early(), two())
    row("taken")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: not trivial
// CHECK: read: ok
// CHECK: taken: ok
