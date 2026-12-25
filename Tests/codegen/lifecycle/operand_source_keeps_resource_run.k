// The local that an argument is bound to ahead of a call is destroyed where the
// `@move` of its class leaves it something that the destructor gives back: an entry
// under its own address, or a handle in a part whose `@move` opens a second one.

import std::io::println

static open:   [bool; 16]  = [false; 16]
static twice:  i32         = 0
static places: [usize; 16] = [0; 16]

fn open_one() -> i32 {
    var i: usize = 1
    while i < 15 && open[i] {
        ++i
    }

    open[i] = true
    return i as i32
}

/// How many handles were opened depends on how often a value was moved, so a
/// row counts those left open and those closed a second time.
fn close(n: i32) {
    if n > 0 {
        if !open[n as usize] {
            ++twice
        }

        open[n as usize] = false
    }
}

fn enter(p: usize) {
    var i: usize = 0
    while i < 15 && places[i] != 0 {
        ++i
    }

    places[i] = p
}

fn leave(p: usize) {
    for var i: usize = 0; i < 16; ++i {
        if places[i] == p {
            places[i] = 0
        }
    }
}

/// Prints what is left open or entered, and clears it for the next row.
fn say(const what: string) {
    var left: i32 = 0
    for var i: usize = 0; i < 16; ++i {
        if open[i] {
            ++left
        }

        if places[i] != 0 {
            ++left
        }

        open[i]   = false
        places[i] = 0
    }

    println(f"{what}: {left} left, {twice} closed twice")
    twice = 0
}

class Entered {
    pub var n: i32 = 0

    fn Entered(self, n: i32) {
        self.n = n
        enter(unsafe ((&self) as unsafe *void) as usize)
    }

    @move fn Entered(self, other: Self) {
        self.n = other.n
    }

    fn op finally(self) {
        leave(unsafe ((&self) as unsafe *void) as usize)
    }
}

/// Opens a second handle when it is moved, and has no destructor.
class Second {
    pub var fd: i32 = 0

    fn Second(self) { }

    @move fn Second(self, other: Self) {
        self.fd = if other.fd != 0 => open_one() else => 0
    }
}

/// Hands its handle over and leaves a new one in its source.
class Refilled {
    pub var fd: i32 = 0

    fn Refilled(self) { }

    @move fn Refilled(self, other: Self) {
        self.fd  = other.fd
        other.fd = if self.fd != 0 => open_one() else => 0
    }
}

class HoldsSecond {
    var h: Second

    fn HoldsSecond(self, n: i32) {
        self.h.fd = open_one()
    }

    @move fn HoldsSecond(self, other: Self) {
        self.h = other.h
    }

    fn op finally(self) {
        close(self.h.fd)
    }
}

class HoldsRefilled {
    var h: Refilled

    fn HoldsRefilled(self, n: i32) {
        self.h.fd = open_one()
    }

    @move fn HoldsRefilled(self, other: Self) {
        self.h = other.h
    }

    fn op finally(self) {
        close(self.h.fd)
    }
}

fn may(c: bool) panic -> i32 {
    if c {
        panic "left"
    }

    return 1
}

@no_inline fn entered(x: Entered, k: i32) { }

@no_inline fn second(x: HoldsSecond, k: i32) { }

@no_inline fn refilled(x: HoldsRefilled, k: i32) { }

fn row(c: bool) {
    try {
        entered(Entered(1), may(c))
    } catch { }
    say("its own address")
    try {
        second(HoldsSecond(1), may(c))
    } catch { }
    say("a part that opens a second handle")
    try {
        refilled(HoldsRefilled(1), may(c))
    } catch { }
    say("a part that refills its source")
}

fn main() -> i32 {
    row(false)
    row(true)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      its own address: 0 left, 0 closed twice
// CHECK-NEXT: a part that opens a second handle: 0 left, 0 closed twice
// CHECK-NEXT: a part that refills its source: 0 left, 0 closed twice
// CHECK-NEXT: its own address: 0 left, 0 closed twice
// CHECK-NEXT: a part that opens a second handle: 0 left, 0 closed twice
// CHECK-NEXT: a part that refills its source: 0 left, 0 closed twice
