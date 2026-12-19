// XFAIL: *
// Every std::iter adapter and consumer takes `void` as the item type, with
// no code in the user's iterator for it: the item is a unit value that
// moves through map, filter, enumerate, chain, take, skip, peekable and into
// a vector like any other. Waits on `void` as an ordinary generic
// argument, inside `void?` and the iterator machinery.

import std::iter::*

class Src {
    var n: i64

    fn Src(self, n: i64) {
        self.n = n
    }
}

extend Src impl Iterator {
    type Item = void
    fn next(self) -> void? {
        if self.n == 0 {
            return null
        }

        self.n -= 1
        return ()
    }
}

var seen: i64 = 0

fn count_step(a: usize, x: void) -> usize = a + 1
fn each(x: void) { seen += 1 }
fn seven(x: void) -> u32 = 7
fn add(a: u32, b: u32) -> u32 = a + b
fn keep(p: *const void) -> bool = true
fn pair_step(a: usize, e: (usize, void)) -> usize = a + e.0

fn main() -> i32 {
    if iter(Src(3)).count() != 3 { return 1 }
    if iter(Src(3)).fold<usize>(0, count_step) != 3 { return 2 }
    iter(Src(3)).for_each(each)
    if seen != 3 { return 3 }
    if iter(Src(3)).map<u32>(seven).fold<u32>(0, add) != 21 { return 4 }
    if iter(Src(3)).filter(keep).count() != 3 { return 5 }
    if iter(Src(3)).enumerate().fold<usize>(0, pair_step) != 3 { return 6 }
    if iter(Src(3)).chain(Src(2)).count() != 5 { return 7 }
    if iter(Src(5)).take(3).count() != 3 { return 8 }
    if iter(Src(5)).skip(2).count() != 3 { return 9 }
    if iter(Src(6)).step_by(2).count() != 3 { return 10 }

    var it = iter(Src(3)).peekable()
    if !it.peek()? { return 11 }
    if it.count() != 3 { return 12 }

    var v: [void] = iter(Src(4)).collect<[void]>()
    if v.size() != 4 { return 13 }
    if !iter(Src(2)).last()? { return 14 }
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
