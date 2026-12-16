// A clause on an associated type (`requires J::Item impl Score`) gives the
// body Score's members, so every file that instantiates it needs the witness of
// the associated type: for a function, a class, a member's own clause and an
// extension, with the argument inferred and written.

import self::rows::*

class Word {
    var n: i32
    fn Word(self, n: i32) {
        self.n = n
    }
}

extend Word impl Score {
    fn score(const self) -> i32 {
        return self.n * 10
    }
}

class Words {
    var done: bool = false
    fn Words(self) { }
}

extend Words impl Source {
    type Item = Word
    fn next(self) -> Word? {
        if self.done {
            return null
        }

        self.done = true
        return Word(5)
    }
}

// each shape has an element type of its own: one row in this file serves them all
fn main() -> i32 {
    if drain(Once<i32>(3)) != 3 || drain<Once<i32>>(Once<i32>(2)) != 2 {
        return 1
    }

    if drain(Words()) != 50 {
        return 2
    }

    var d = Drainer<Once<u8>>(Once<u8>(4))
    var e = Drainer(Words())
    if d.one() != 104 || e.one() != 50 {
        return 3
    }

    var f = Feed(Once<i16>(7))
    if f.one() != 207 || f.one() != 0 {
        return 4
    }

    var g = Feed(Once<u16>(7))
    if g.two() != 307 {
        return 5
    }

    if drain_twice(Once<u32>(1), Once<u32>(2)) != 803 {
        return 6
    }

    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
