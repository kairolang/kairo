// `from_pairs` builds a map from any `Iterator` of `(K, V)`: a generator and a
// chain from `iter`. A later key replaces an earlier one; an empty walk gives
// an empty map.

import std::io
import std::iter::*

var bad = 0
fn ck(c: bool, w: string) { if !c { bad += 1; io::println(f"FAIL {w}") } }

fn gen() -> yield (i32, i32) {
    yield (1, 10)
    yield (2, 20)
    yield (1, 11)
}

fn nothing() -> yield (i32, i32) {
    if false { yield (0, 0) }
}

fn first_key(p: *const (i32, i32)) -> bool = p->0 == 1
fn take_pairs(m: HashMap<i32, i32>) -> usize = m.size()

fn main() -> i32 {
    // generator: a later key replaces an earlier one
    var a = HashMap<i32, i32>::from_pairs(gen())
    ck(a.size() == 2, "gen size")
    ck(*unwrap!(a.get(1)) == 11, "gen last wins")
    ck(*unwrap!(a.get(2)) == 20, "gen second")

    // a vector of tuples, through the std chain (sized: pre-reserves)
    var v: [(i32, i32)] = [(3, 30), (4, 40), (3, 33)]
    var b = HashMap<i32, i32>::from_pairs(iter(v.iter()).copied())
    ck(b.size() == 2, "vec size")
    ck(*unwrap!(b.get(3)) == 33, "vec last wins")

    // empty
    var e = HashMap<i32, i32>::from_pairs(nothing())
    ck(e.is_empty(), "empty")

    // inferred K, V from the parameter's type
    ck(take_pairs(HashMap<i32, i32>::from_pairs(iter(gen()).filter(first_key))) == 1, "inferred J: a chain")
    return bad
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
