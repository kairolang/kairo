// A closure declared panic(...) inside a generic function is a value of a
// function type like any other: it is stored, called and returned from at
// each instance, with a type that copies and with one that only moves.
import std::io
import sys::error::*

pub class MoveOnly {
    pub var id: i32
    pub fn MoveOnly(self, id: i32) {
        self.id = id
    }

    @move
    pub fn MoveOnly(self, other: Self) {
        self.id = other.id
    }
}

fn <T> through(v: T, bad: bool) panic(NotFound) -> T {
    var give = fn (x: T, fail: bool) panic(NotFound) -> T {
        if fail {
            panic NotFound()
        }

        return x
    }

    return give(v, bad)
}

fn main() -> i32 {
    var a = try through(4, false) catch => 0
    var b = try through(5, true) catch => 50
    var c = try through(MoveOnly(6), false) catch => MoveOnly(0)
    var d = try through(MoveOnly(7), true) catch => MoveOnly(70)
    io::println(f"{a} {b} {c.id} {d.id}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// Inside a generic function the type inferred for the variable leaves out
// the closure's panic(...), so the backend finds no conversion from the
// closure to it.
// XFAIL: *
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 4 50 6 70
