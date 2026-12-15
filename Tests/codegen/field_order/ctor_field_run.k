// A field whose type has a constructor or a destructor keeps its place:
// every field declared before it is stored before it, so such fields are
// built in declared order and destroyed in reverse. The plain fields
// between two of them are stored in the order that leaves the least
// padding, and `sizeof` agrees in a declaration-scope `eval if` and at
// run time. `@layout(declared)` keeps the whole record as written.

import std::io::println

var log:  i32 = 0
var made: i32 = 0

class Guard {
    pub var id: i32 = 0

    fn Guard(self) {
        made += 1
        self.id = made
    }

    @move fn Guard(self, other: Self) = default

    fn op finally(self) {
        log = log * 10 + self.id
    }
}

// Stored b, a, first, d, c, second: 32 bytes, 40 as declared.
struct Held {
    var a:      u8
    var b:      u64
    var first:  Guard
    var c:      u8
    var d:      u64
    var second: Guard
}

// No field crosses g: stored as declared, 24 bytes.
struct Wall { var a: u8; var g: Guard; var b: u64; var c: u8 }

// Stored b, a, c, g: 16 bytes, 24 as declared.
class Box {
    pub var a: u8    = 0
    pub var b: u64   = 0
    pub var c: u8    = 0
    pub var g: Guard
}

@layout(declared)
struct HeldDecl {
    var a:      u8
    var b:      u64
    var first:  Guard
    var c:      u8
    var d:      u64
    var second: Guard
}

eval if (sizeof Held == 32) && (sizeof HeldDecl == 40) {
    fn held_ok() -> bool {
        return true
    }
} else {
    fn held_ok() -> bool {
        return false
    }
}

fn build_and_drop() -> i32 {
    var h   = Held { a: 1, b: 2, c: 3, d: 4 }
    var *ph = &h
    if ((&h.b as usize) - (ph as usize)) != 0 {
        return 1
    }

    if ((&h.a as usize) - (ph as usize)) != 8 {
        return 2
    }

    if ((&h.first as usize) - (ph as usize)) != 12 {
        return 3
    }

    if ((&h.d as usize) - (ph as usize)) != 16 {
        return 4
    }

    if ((&h.c as usize) - (ph as usize)) != 24 {
        return 5
    }

    if ((&h.second as usize) - (ph as usize)) != 28 {
        return 6
    }

    if (h.a != 1) || (h.b != 2) || (h.c != 3) || (h.d != 4) {
        return 7
    }

    // Built in declared order.
    if (h.first.id != 1) || (h.second.id != 2) {
        return 8
    }

    return 0
}

fn main() -> i32 {
    if !held_ok() {
        return 1
    }

    if (sizeof Held != 32) || (alignof Held != 8) {
        return 2
    }

    if sizeof Wall != 24 {
        return 3
    }

    if sizeof Box != 16 {
        return 4
    }

    if sizeof HeldDecl != 40 {
        return 5
    }

    // Destroyed in reverse declared order: second, then first.
    var r = build_and_drop()
    if r != 0 {
        return 10 + r
    }

    println(f"dropped {log}")
    if log != 21 {
        return 20
    }

    // As declared.
    var k   = HeldDecl { a: 1, b: 2, c: 3, d: 4 }
    var *pk = &k
    if ((&k.b as usize) - (pk as usize)) != 8 {
        return 30
    }

    if ((&k.first as usize) - (pk as usize)) != 16 {
        return 31
    }

    if ((&k.second as usize) - (pk as usize)) != 32 {
        return 32
    }

    var w   = Wall { a: 1, b: 2, c: 3 }
    var *pw = &w
    if ((&w.g as usize) - (pw as usize)) != 4 {
        return 40
    }

    if ((&w.b as usize) - (pw as usize)) != 8 {
        return 41
    }

    if ((&w.c as usize) - (pw as usize)) != 16 {
        return 42
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines < %t.out
// OUT: dropped 21
