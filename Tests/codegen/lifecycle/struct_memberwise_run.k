// A struct is its fields: copying one copies each field, moving it moves each
// field and destroying it destroys each field, by that field's own rules,
// and the struct runs no code of its own. `Pair` copies through Counted's
// @copy (once for `var b = a`) and is destroyed through Counted's
// destructor (once for each of a and b); `Holder` moves through Mover's
// @move when it is handed to `take` for the last time. A destructor written
// in the struct itself is S110E (the second RUN writes one in).

import std::io::println

var copies: i32 = 0
var moves:  i32 = 0
var drops:  i32 = 0

class Counted {
    pub var id: i32 = 0
    fn Counted(self, id: i32) { self.id = id }
    @copy fn Counted(self, const other: Self) {
        self.id = other.id
        copies += 1
    }
    fn op finally(self) { drops += 1 }
}

class Mover {
    pub var id: i32 = 0
    fn Mover(self, id: i32) { self.id = id }
    @move fn Mover(self, other: Self) {
        self.id = other.id
        other.id = 0
        moves += 1
    }
}

struct Pair {
    var c: Counted = Counted(0)
    var n: i32
    // [own-dtor] fn op finally(self) { drops += 100 }
}

struct Holder {
    var m: Mover = Mover(0)
    var n: i32
}

fn take(h: Holder) -> i32 { return h.m.id + h.n }

fn copy_and_drop() -> i32 {
    var a = Pair { c: Counted(1), n: 2 }
    var b = a
    b.c.id = 5
    return a.c.id + b.c.id
}

fn main() -> i32 {
    var sum = copy_and_drop()
    println(f"copy: sum {sum} copies {copies} drops {drops}")

    var h = Holder { m: Mover(7), n: 1 }
    moves = 0
    var got = take(h)
    println(f"move: got {got} moves {moves}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT: copy: sum 6 copies 1 drops 2
// OUT-NEXT: move: got 8 moves 1
// RUN: sed 's|// \[own-dtor\] ||' %s > %t.k
// RUN: { %kairo %t.k --syntax-only 2>&1 || true; } | %FileCheck %s --check-prefix=OWN
// OWN: :38:5: error [S110E]: a struct cannot declare a destructor ('op finally')
