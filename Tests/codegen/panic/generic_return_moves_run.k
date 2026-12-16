// A generic function that may panic moves the value it returns, a parameter
// or a local, as it does when it cannot panic: a type that only moves
// compiles, and one that copies is copied. Every object built is destroyed once.
import std::io
import sys::error::*

static live: i32 = 0

pub class MoveOnly {
    pub var id: i32
    pub fn MoveOnly(self, id: i32) {
        self.id = id
        live += 1
    }

    @move
    pub fn MoveOnly(self, other: Self) {
        self.id  = other.id
        other.id = -1
        live += 1
    }

    fn op finally(self) {
        live -= 1
    }
}

pub class Copied {
    pub var id: i32
    pub fn Copied(self, id: i32) {
        self.id = id
        live += 1
    }

    @copy
    pub fn Copied(self, const other: Self) {
        self.id = other.id
        live += 1
    }

    fn op finally(self) {
        live -= 1
    }
}

fn <T> parameter(v: T, bad: bool) panic(NotFound) -> T {
    if bad {
        panic NotFound()
    }

    return v
}

fn <T> local(v: T, bad: bool) panic(NotFound) -> T {
    var w = v
    if bad {
        panic NotFound()
    }

    return w
}

fn <T> in_closure(v: T, bad: bool) panic(NotFound) -> T {
    var give = fn (x: T, fail: bool) panic(NotFound) -> T {
        if fail {
            panic NotFound()
        }

        return x
    }

    return give(v, bad)
}

fn run() {
    var a = try parameter(MoveOnly(1), false) catch => MoveOnly(0)
    var b = try local(MoveOnly(2), false) catch => MoveOnly(0)
    var c = try parameter(MoveOnly(3), true) catch => MoveOnly(30)
    var d = try in_closure(MoveOnly(4), false) catch => MoveOnly(0)
    io::println(f"move only {a.id} {b.id} {c.id} {d.id}")

    var e = try parameter(Copied(5), false) catch => Copied(0)
    var g = try local(Copied(6), true) catch => Copied(60)
    io::println(f"copied {e.id} {g.id}")

    var s  = try parameter("text", false) catch => ""
    var n  = try parameter(7, false) catch => 0
    var p? = try parameter<i32?>(null, false) catch => 1
    io::println(f"{s} {n} {p == null}")
}

fn main() -> i32 {
    run()
    io::println(f"live {live}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      move only 1 2 30 4
// CHECK-NEXT: copied 5 60
// CHECK-NEXT: text 7 true
// CHECK-NEXT: live 0
