// The function a call runs is only known when it runs, and it gives its
// by-value parameter a new value. The value the call passed ends then, also
// where it was bound to a local ahead of the call.

import std::io::println

var made:  [i32; 128] = [0; 128]
var ended: [i32; 128] = [0; 128]

/// A value 0 holds nothing; every other one is counted by its number when it
/// is made and when it ends.
fn born(id: i32) {
    if id != 0 {
        made[id as usize] += 1
    }
}

fn died(id: i32) {
    if id != 0 {
        ended[id as usize] += 1
    }
}

/// How often each number made since the last row ended.
fn row(const name: string) {
    var s = name.copy() + ":"
    for var i: usize = 0; i < 128; ++i {
        if made[i] != 0 || ended[i] != 0 {
            s += f" {i} ended {ended[i]} of {made[i]},"
        }

        made[i]  = 0
        ended[i] = 0
    }

    println(s)
}

/// Its move is memberwise and leaves the number too, so only its destructor
/// tells what it holds.
class Hold {
    pub var id: i32

    fn Hold(self, id: i32) {
        self.id = id
        born(id)
    }

    @move fn Hold(self, other: Self) = default

    fn op finally(self) {
        died(self.id)
    }
}

@no_inline fn yes() -> bool {
    return true
}

fn plain(x: Hold, c: bool) {
    x = Hold(0)
}

class Base {
    fn Base(self) { }

    virtual fn run(const self, x: Hold, c: bool) {
        x = Hold(0)
    }
}

fn main() -> i32 {
    var f: fn (Hold, bool) -> void = plain
    f(Hold(1), yes())
    row("value")
    var g = fn (x: Hold, c: bool) {
        x = Hold(0)
    }

    g(Hold(1), yes())
    row("closure")
    var b = Base()
    b.run(Hold(1), yes())
    row("virtual")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: value: 1 ended 1 of 1,
// CHECK: closure: 1 ended 1 of 1,
// CHECK: virtual: 1 ended 1 of 1,
