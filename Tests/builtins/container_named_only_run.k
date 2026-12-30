// A list, a slice, a map and a set of a type an f-string could not print, or
// prints only as an address, build in a program that names them and never asks
// for their text: a class nested in the class that holds the containers, a
// struct with a union field, a class that only moves and has no text, a class
// whose `repr` needs a mutable value, and a function type.

import std::io::println

union Word {
    var a: i32
    var b: f32
}

struct Tagged {
    var tag:  i32
    var word: Word
}

extend Tagged impl Hash {
    pub fn hash(const self, @inout h: Hasher) {
        self.tag.hash(&h)
    }

    pub fn op == (const self, const o: Self) -> bool {
        return self.tag == o.tag
    }
}

class Moved {
    pub var n: i32
    pub fn Moved(self, n: i32) {
        self.n = n
    }

    @move pub fn Moved(self, o: Self) = default
    pub fn hash(const self, @inout h: Hasher) {
        self.n.hash(&h)
    }

    pub fn op == (const self, const o: Self) -> bool {
        return self.n == o.n
    }
}

class Mutable {
    pub var n: i32 = 1
    pub fn repr(self) -> string {
        self.n += 1
        return "m"
    }

    pub fn hash(const self, @inout h: Hasher) {
        self.n.hash(&h)
    }

    pub fn op == (const self, const o: Self) -> bool {
        return self.n == o.n
    }
}

class Outer {
    pub class Entry {
        pub var a: i32 = 1
        pub fn Entry(self) { }
        pub fn hash(const self, @inout h: Hasher) {
            self.a.hash(&h)
        }

        pub fn op == (const self, const o: Self) -> bool {
            return self.a == o.a
        }
    }

    pub var list: [Self::Entry]
    pub var map:  {i32: Self::Entry}
    pub var set:  {Self::Entry}
    pub fn Outer(self) { }
}

fn <T> length(const s: [const T;]) -> usize {
    return s.size()
}

fn twice(n: i32) -> i32 {
    return n * 2
}

fn main() -> i32 {
    var o = Outer()
    o.list.push(Outer::Entry())
    o.map.insert(1, Outer::Entry())
    o.set.insert(Outer::Entry())
    println(
        f"nested {o.list.size()} {length(o.list[..])} {o.map.size()} {o.set.size()}",
    )

    var tl: [Tagged]      = [Tagged { tag: 1, word: Word { a: 1 } }]
    var tm: {i32: Tagged}
    var ts: {Tagged}
    println(f"union {tl.size()} {length(tl[..])} {tm.size()} {ts.size()}")

    var ml: [Moved]
    ml.push(Moved(1))
    var mm: {i32: Moved}
    mm.insert(1, Moved(2))
    var ms: {Moved}
    ms.insert(Moved(3))
    println(f"moved {ml.size()} {length(ml[..])} {mm.size()} {ms.size()}")

    var ul: [Mutable]      = [Mutable()]
    var um: {i32: Mutable}
    var us: {Mutable}
    println(f"mutable {ul.size()} {length(ul[..])} {um.size()} {us.size()}")

    var fl: [fn (i32) -> i32]      = [twice]
    var fm: {i32: fn (i32) -> i32}
    fm.insert(1, twice)
    println(f"function {fl.size()} {length(fl[..])} {fm.size()} {fl[0](4)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      nested 1 1 1 1
// CHECK-NEXT: union 1 1 0 0
// CHECK-NEXT: moved 1 1 1 1
// CHECK-NEXT: mutable 1 1 0 0
// CHECK-NEXT: function 1 1 1 8
