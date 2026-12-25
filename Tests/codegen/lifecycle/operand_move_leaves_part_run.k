// A written '@move' takes the number and leaves a part in its source. The
// operand is bound to a local ahead of the call, so that local's destructor
// is what ends the part.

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

/// The same, with the number taken behind a condition.
class Cond {
    pub var id:   i32
    pub var part: Part

    fn Cond(self, id: i32) {
        self.id   = id
        self.part = Part(id + 100)
        born(id)
    }

    @move fn Cond(self, other: Self) {
        self.id   = 0
        self.part = Part(0)
        if other.id > 0 {
            self.id  = other.id
            other.id = 0
        }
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

class Two {
    fn Two(self) { }

    fn keep(const self, x: Some, y: Some) { }
}

struct Rec {
    pub var a: Some = Some(0)
    pub var b: Some = Some(0)
}

enum Pay {
    None,
    Both { a: Some, b: Some },
}

@no_inline fn yes() -> bool {
    return true
}

@no_inline fn make(id: i32) -> Some {
    return Some(id)
}

@no_inline fn two(x: Some, y: Some) { }

@no_inline fn flag(x: Some, c: bool) { }

@no_inline fn flag_cond(x: Cond, c: bool) { }

@no_inline fn flag_all(x: All, c: bool) { }

@no_inline fn takes(x: Some, c: bool) {
    if c {
        var q = x
    }
}

fn swapped(a: Some, b: Some) {
    var t = a
    a = b
    b = t
}

fn main() -> i32 {
    two(Some(1), Some(2))
    row("two temporaries")
    flag(Some(1), yes())
    row("a call behind")
    takes(Some(1), yes())
    row("a call behind, taken")
    two(make(1), make(2))
    row("two calls")
    Two().keep(Some(1), Some(2))
    row("method")
    two(y: Some(1), x: Some(2))
    row("by name")
    {
        var r = Rec { b: Some(1), a: Some(2) }
    }

    row("record out of order")
    {
        var e = Pay::Both { b: Some(1), a: Some(2) }
    }

    row("payload out of order")
    two(if yes() => Some(1) else => make(3), Some(2))
    row("if")
    swapped(Some(1), Some(2))
    row("swap")
    flag_cond(Cond(1), yes())
    row("behind a condition")
    flag_all(All(1), yes())
    row("nothing left")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: two temporaries: 1 ended 1 of 1, 2 ended 1 of 1, 101 ended 1 of 1, 102 ended 1 of 1,
// CHECK: a call behind: 1 ended 1 of 1, 101 ended 1 of 1,
// CHECK: a call behind, taken: 1 ended 1 of 1, 101 ended 1 of 1,
// CHECK: two calls: 1 ended 1 of 1, 2 ended 1 of 1, 101 ended 1 of 1, 102 ended 1 of 1,
// CHECK: method: 1 ended 1 of 1, 2 ended 1 of 1, 101 ended 1 of 1, 102 ended 1 of 1,
// CHECK: by name: 1 ended 1 of 1, 2 ended 1 of 1, 101 ended 1 of 1, 102 ended 1 of 1,
// CHECK: record out of order: 1 ended 1 of 1, 2 ended 1 of 1, 101 ended 1 of 1, 102 ended 1 of 1,
// CHECK: payload out of order: 1 ended 1 of 1, 2 ended 1 of 1, 101 ended 1 of 1, 102 ended 1 of 1,
// CHECK: if: 1 ended 1 of 1, 2 ended 1 of 1, 101 ended 1 of 1, 102 ended 1 of 1,
// CHECK: swap: 1 ended 1 of 1, 2 ended 1 of 1, 101 ended 1 of 1, 102 ended 1 of 1,
// CHECK: behind a condition: 1 ended 1 of 1, 101 ended 1 of 1,
// CHECK: nothing left: 1 ended 1 of 1, 101 ended 1 of 1,
