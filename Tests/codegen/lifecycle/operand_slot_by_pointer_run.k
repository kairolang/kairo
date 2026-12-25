// A destructor that writes through a pointer field reads that field. Where the
// `@move` leaves the source a pointer of its own, the source has something to give
// back, so the local that an argument is bound to ahead of a call is destroyed. A
// pointer that the `@move` only hands over leaves nothing behind.

import std::io::println

struct Slot {
    var used: bool = false
}

static s0: Slot = Slot {}
static s1: Slot = Slot {}
static s2: Slot = Slot {}
static s3: Slot = Slot {}

fn nth(i: i32) -> *Slot {
    if i == 0 {
        return &s0
    }

    if i == 1 {
        return &s1
    }

    if i == 2 {
        return &s2
    }

    return &s3
}

fn take_slot() -> *Slot {
    var i: i32 = 0
    while i < 3 && nth(i)->used {
        ++i
    }

    nth(i)->used = true
    return nth(i)
}

/// The slots in use, all of them given back for the next row.
fn left() -> i32 {
    var n: i32 = 0
    for var i: i32 = 0; i < 4; ++i {
        if nth(i)->used {
            ++n
        }

        nth(i)->used = false
    }

    return n
}

class Own {
    pub var n: i32   = 0
    var     s: *Slot

    fn Own(self, n: i32) {
        self.n = n
        self.s = take_slot()
    }

    @move fn Own(self, other: Self) {
        self.n = other.n
        self.s = take_slot()
    }

    fn op finally(self) {
        self.s->used = false
    }
}

struct Hold {
    var s: *Slot
}

class Inner {
    pub var n: i32  = 0
    var     h: Hold

    fn Inner(self, n: i32) {
        self.n = n
        self.h = Hold { s: take_slot() }
    }

    @move fn Inner(self, other: Self) {
        self.n = other.n
        self.h = Hold { s: take_slot() }
    }

    fn op finally(self) {
        self.h.s->used = false
    }
}

struct Gate {
    var ends: i32 = 0
}

static gate: Gate = Gate {}

class Handed {
    pub var n: i32    = 0
    var     g: *Gate?

    fn Handed(self, n: i32) {
        self.n = n
        self.g = &gate
    }

    @move fn Handed(self, other: Self) {
        self.n  = other.n
        self.g  = other.g
        other.g = &null
    }

    fn op finally(self) {
        if self.g != &null {
            self.g->ends += 1
        }
    }
}

fn may(c: bool) panic -> i32 {
    if c {
        panic "left"
    }

    return 1
}

@no_inline fn own(x: Own, k: i32) { }
@no_inline fn inner(x: Inner, k: i32) { }
@no_inline fn handed(x: Handed, k: i32) { }

fn row(c: bool) {
    const how = if c => "panics" else => "returns"
    try {
        own(Own(1), may(c))
    } catch { }
    println(f"a slot of its own, {how}: {left()} left")
    try {
        inner(Inner(1), may(c))
    } catch { }
    println(f"in a struct, {how}: {left()} left")
    try {
        handed(Handed(1), may(c))
    } catch { }
    println(f"handed over, {how}: {gate.ends} ended")
    gate.ends = 0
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
// CHECK:      a slot of its own, returns: 0 left
// CHECK-NEXT: in a struct, returns: 0 left
// CHECK-NEXT: handed over, returns: 1 ended
// CHECK-NEXT: a slot of its own, panics: 0 left
// CHECK-NEXT: in a struct, panics: 0 left
// CHECK-NEXT: handed over, panics: 1 ended
