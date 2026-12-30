// A type's header (its generic parameters and their bounds, `requires`, the
// impl list, an extension's target) is looked up from the scope around the
// declaration, so a `type Item` in the body does not answer the header's
// `impl Item`: in every header below `Item` is the interface. Inside the
// body the alias is what `Self::Item` and a bare `Item` name; the bare one
// warns SC243W, and no header line does.

import std::iter::*
import std::io

interface Item {
    fn make(k: i64) -> Self
    fn key(const self) -> i64
}

class Num impl Item {
    var k: i64

    fn Num(self, k: i64) {
        self.k = k
    }

    fn make(k: i64) -> Num = Num(k)
    fn key(const self) -> i64 = self.k
}

class <E impl Item> Upto {
    var lo: i64
    var hi: i64

    pub fn Upto(self, n: i64) {
        self.lo = 0
        self.hi = n
    }
}

extend <E impl Item> Upto<E> impl Iterator {
    type Item = E
    fn next(self) -> E? {
        if self.lo == self.hi {
            return null
        }

        self.lo += 1
        return E::make(self.lo - 1)
    }
}

class <E impl Item> Box {
    type Item = E
    var v: Self::Item

    fn Box(self, k: i64) {
        self.v = E::make(k)
    }

    fn get(const self) -> Item = E::make(self.v.key() + 1)
}

struct <E impl Item> Cell {
    type Item = E
    var v: Self::Item

    fn Cell(self, k: i64) {
        self.v = E::make(k * 10)
    }
}

class Key impl Item {
    type Item = i64
    var k: Self::Item

    fn Key(self, k: i64) {
        self.k = k
    }

    fn make(k: i64) -> Key = Key(k)
    fn key(const self) -> i64 = self.k
}

interface <E impl Item> Source {
    type Item = E
    fn take(self) -> Self::Item
}

class NumSource impl Source<Num> {
    type Item = Num
    fn take(self) -> Num = Num(7)
}

fn <T impl Item> twice(x: T) -> i64 = T::make(x.key() * 2).key()

fn main() -> i32 {
    var s = ""
    var v = iter(Upto<Num>(3)).collect<[Num]>()
    for var i: usize = 0; i < v.size(); i += 1 {
        s.push_string(f"{v[i].key()} ")
    }

    var b = Box<Num>(4)
    var c = Cell<Num>(5)
    var src = NumSource()
    io::println(f"ext: {s}")
    io::println(f"class: {b.v.key()} {b.get().key()}")
    io::println(f"struct: {c.v.key()}")
    io::println(f"impl list: {twice(Key(21))}")
    io::println(f"interface: {src.take().key()}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: ext: 0 1 2
// OUT: class: 4 5
// OUT: struct: 50
// OUT: impl list: 42
// OUT: interface: 7
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG: header_names_enclosing_scope.k:57:27: warning [SC243W]: type alias 'Item' of 'Box' is named without a qualifier; write 'Self::Item' so it reads as a member
