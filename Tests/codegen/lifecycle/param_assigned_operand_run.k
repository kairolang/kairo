// A function gives its by-value parameter a new value. The value the call
// passed ends then, also where the operand was bound to a local ahead of the
// call because a later operand is a call.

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

class Part {
    pub var id: i32

    fn Part(self, id: i32) {
        self.id = id
        born(id)
    }

    @move fn Part(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }

    fn op finally(self) {
        died(self.id)
    }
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

/// Its move leaves 'part' where it is.
class Some {
    pub var id:   i32
    pub var part: Part

    fn Some(self, id: i32) {
        self.id   = id
        self.part = Part(id + 100)
        born(id)
    }

    @move fn Some(self, other: Self) {
        self.id   = other.id
        self.part = Part(0)
        other.id  = 0
    }

    fn op finally(self) {
        died(self.id)
    }
}

/// Its move leaves nothing.
class All {
    pub var id:   i32
    pub var part: Part

    fn All(self, id: i32) {
        self.id   = id
        self.part = Part(id + 100)
        born(id)
    }

    @move fn All(self, other: Self) {
        self.id   = other.id
        self.part = other.part
        other.id  = 0
    }

    fn op finally(self) {
        died(self.id)
    }
}

@no_inline fn yes() -> bool {
    return true
}

fn eat_hold(x: Hold) { }

fn refill_hold(x: Hold, y: Hold, c: bool) {
    if c {
        eat_hold(x)
    }

    x = y
}

fn set_hold(x: Hold, c: bool) {
    x = Hold(0)
}

fn set_some(x: Some, c: bool) {
    x = Some(0)
}

fn eat_all(x: All) { }

fn refill_all(x: All, y: All, c: bool) {
    if c {
        eat_all(x)
    }

    x = y
}

fn set_all(x: All, c: bool) {
    x = All(0)
}

fn <T> refill(x: T, y: T, c: bool) {
    x = y
}

fn main() -> i32 {
    set_hold(Hold(1), yes())
    row("hold, set")
    refill_hold(Hold(1), Hold(2), false)
    row("hold, refill")
    refill<Hold>(Hold(1), Hold(2), false)
    row("hold, generic")
    set_some(Some(1), yes())
    row("some, set")
    set_all(All(1), yes())
    row("all, set")
    refill_all(All(1), All(2), false)
    row("all, refill")
    refill<All>(All(1), All(2), false)
    row("all, generic")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: hold, set: 1 ended 1 of 1,
// CHECK: hold, refill: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: hold, generic: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: some, set: 1 ended 1 of 1, 100 ended 1 of 1, 101 ended 1 of 1,
// CHECK: all, set: 1 ended 1 of 1, 100 ended 1 of 1, 101 ended 1 of 1,
// CHECK: all, refill: 1 ended 1 of 1, 2 ended 1 of 1, 101 ended 1 of 1, 102 ended 1 of 1,
// CHECK: all, generic: 1 ended 1 of 1, 2 ended 1 of 1, 101 ended 1 of 1, 102 ended 1 of 1,
