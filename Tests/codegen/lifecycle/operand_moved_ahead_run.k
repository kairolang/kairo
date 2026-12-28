// A local moved into an argument that a later operand makes the call bind ahead
// ends once, whatever the function does with its parameter on the path taken: a
// function whose body is not known, and one that assigns on another path.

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

fn keep(x: Hold, c: bool) {
    if c { }
}

fn put(x: Hold, c: bool) {
    if !c {
        x = Hold(0)
    }
}

fn <T> put_any(x: T, y: T, c: bool) {
    if !c {
        x = y
    }
}

class Base {
    fn Base(self) { }

    virtual fn run(const self, x: Hold, c: bool) {
        if c { }
    }
}

interface Runs {
    fn run(const self, x: Hold, c: bool) -> void
}

class One impl Runs {
    fn One(self) { }

    fn run(const self, x: Hold, c: bool) -> void {
        if c { }
    }
}

fn <R impl Runs> bound(const r: R) {
    var a = Hold(1)
    r.run(a, ({ a = Hold(0); yes() }))
}

fn main() -> i32 {
    {
        var f: fn (Hold, bool) -> void = keep
        var a                          = Hold(1)
        f(a, ({ a = Hold(0); yes() }))
    }

    row("value")
    {
        var b = Base()
        var a = Hold(1)
        b.run(a, ({ a = Hold(0); yes() }))
    }

    row("virtual")
    bound(One())
    row("interface")
    {
        var a = Hold(1)
        put(a, ({ a = Hold(0); yes() }))
    }

    row("other path")
    {
        var a = Hold(1)
        put_any(a, ({ a = Hold(0); Hold(0) }), yes())
    }

    row("generic, other path")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: value: 1 ended 1 of 1,
// CHECK: virtual: 1 ended 1 of 1,
// CHECK: interface: 1 ended 1 of 1,
// CHECK: other path: 1 ended 1 of 1,
// CHECK: generic, other path: 1 ended 1 of 1,
