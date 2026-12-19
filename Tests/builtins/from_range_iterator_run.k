// `from_range` builds a set from any `Iterator` over `T`: a generator over a
// range, a chain over a vector, a chain with a map step. A repeated element
// is kept once; an empty walk gives an empty set.

import std::io
import std::iter::*

var bad = 0
fn ck(c: bool, w: string) { if !c { bad += 1; io::println(f"FAIL {w}") } }

fn upto(r: Range<i32>) -> yield i32 {
    for i in r { yield i }
}

fn dups() -> yield i32 {
    yield 1
    yield 2
    yield 1
}

fn nothing() -> yield i32 {
    if false { yield 0 }
}

fn inc(x: i32) -> i32 = x + 1
fn count(s: HashSet<i32>) -> usize = s.size()

fn main() -> i32 {
    var a = HashSet<i32>::from_range(upto(0..5))
    ck(a.size() == 5 && 4 in a && !(5 in a), "range")

    var v: [i32] = [7, 8, 7, 9]
    var b = HashSet<i32>::from_range(iter(v.iter()).copied())
    ck(b.size() == 3 && 7 in b && 9 in b, "vec")

    var d = HashSet<i32>::from_range(dups())
    ck(d.size() == 2, "dups once")

    ck(HashSet<i32>::from_range(nothing()).is_empty(), "empty")
    ck(count(HashSet<i32>::from_range(iter(dups()).map<i32>(inc))) == 2, "inferred J: a chain")
    return bad
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
