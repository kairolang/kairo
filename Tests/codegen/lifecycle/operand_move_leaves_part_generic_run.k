// A generic body binds an operand to a local ahead of the call. What the
// class's '@move' leaves in its source ends once.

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

/// A generic class whose move takes the number and leaves the part.
class <T> Wrap {
    pub var id:   i32
    pub var part: T

    fn Wrap(self, id: i32, part: T) {
        self.id   = id
        self.part = part
        born(id)
    }

    @move fn Wrap(self, other: Self) {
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

@no_inline fn <T> two(x: T, y: T) { }

@no_inline fn <T> flag(x: T, c: bool) { }

fn <T> both(f: fn (i32) -> T) {
    two<T>(f(1), f(2))
}

fn <T> inferred(f: fn (i32) -> T) {
    flag(f(1), yes())
}

fn <T> swapped(a: T, b: T) {
    var t = a
    a = b
    b = t
}

fn some(id: i32) -> Some {
    return Some(id)
}

fn cond(id: i32) -> Cond {
    return Cond(id)
}

fn all(id: i32) -> All {
    return All(id)
}

fn wrap(id: i32) -> Wrap<Some> {
    return Wrap<Some>(id, Some(id + 10))
}

fn main() -> i32 {
    both<Some>(some)
    row("some, two")
    inferred<Some>(some)
    row("some, a call behind")
    swapped<Some>(Some(1), Some(2))
    row("some, swap")
    both<Cond>(cond)
    row("cond, two")
    inferred<Cond>(cond)
    row("cond, a call behind")
    both<All>(all)
    row("all, two")
    inferred<All>(all)
    row("all, a call behind")
    both<Wrap<Some>>(wrap)
    row("wrap, two")
    inferred<Wrap<Some>>(wrap)
    row("wrap, a call behind")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: some, two: 1 ended 1 of 1, 2 ended 1 of 1, 101 ended 1 of 1, 102 ended 1 of 1,
// CHECK: some, a call behind: 1 ended 1 of 1, 101 ended 1 of 1,
// CHECK: some, swap: 1 ended 1 of 1, 2 ended 1 of 1, 101 ended 1 of 1, 102 ended 1 of 1,
// CHECK: cond, two: 1 ended 1 of 1, 2 ended 1 of 1, 101 ended 1 of 1, 102 ended 1 of 1,
// CHECK: cond, a call behind: 1 ended 1 of 1, 101 ended 1 of 1,
// CHECK: all, two: 1 ended 1 of 1, 2 ended 1 of 1, 101 ended 1 of 1, 102 ended 1 of 1,
// CHECK: all, a call behind: 1 ended 1 of 1, 101 ended 1 of 1,
// CHECK: wrap, two: 1 ended 1 of 1, 2 ended 1 of 1, 11 ended 1 of 1, 12 ended 1 of 1, 111 ended 1 of 1, 112 ended 1 of 1,
// CHECK: wrap, a call behind: 1 ended 1 of 1, 11 ended 1 of 1, 111 ended 1 of 1,
