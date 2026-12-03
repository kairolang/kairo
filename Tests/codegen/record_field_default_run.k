// A record with no constructor whose fields all have defaults is built from
// nothing and from braces, a brace initializer overriding the defaults it
// names. The std adapters keep working with defaults on their flag fields:
// a generator of pointers copied, take_while / skip_while / step_by.

import std::iter::*

struct Flag { var on: bool = false  var n: i32 }
class Pair { pub var a: Flag  pub var ok: bool = true }

fn gen(xs: *const [i64]) -> yield *const i64 {
    for var i: usize = 0; i < xs->size(); ++i {
        yield &(*xs)[i]
    }
}

fn small(p: *const i64) -> bool = *p < 3

fn main() -> i32 {
    var f: Flag
    if f.on || f.n != 0 {
        return 1
    }

    var g = Flag{on: true, n: 3}
    if !g.on || g.n != 3 {
        return 2
    }

    var p = Pair()
    if p.a.on || !p.ok {
        return 3
    }

    var q = Pair{a: Flag{on: true, n: 1}, ok: false}
    if !q.a.on || q.ok {
        return 4
    }

    var xs: [i64] = [1, 2, 3, 4, 5]
    if iter(gen(&xs)).copied().collect<[i64]>().size() != 5 {
        return 5
    }

    if iter(xs.iter()).copied().take_while(small).count() != 2 {
        return 6
    }

    if iter(xs.iter()).copied().skip_while(small).count() != 3 {
        return 7
    }

    if iter(xs.iter()).copied().step_by(2).count() != 3 {
        return 8
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
