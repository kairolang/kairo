// `collect` on a chain whose element type is a generic parameter of the calling
// function resolves to one of the two declarations in Lib/std/iter.k (the plain
// one under `requires !(I impl ExactSize)` and the sized one), for sized chains
// and for chains that are not (a `filter` chain): the clause is evaluated for a
// dependent chain type as it is for a concrete element type. The call compiles
// and collects the items.
//

import std::iter::*
import self::inputs::probe::*

fn <E impl Elem> collect_both(n: i64) -> [E] {
    return iter(Both<E>(n)).collect<[E]>()
}

fn main() -> i32 {
    var v = collect_both<i64>(4)
    expect(ints_are(v, [0, 1, 2, 3]), "collect in a generic function")
    return finish()
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe
