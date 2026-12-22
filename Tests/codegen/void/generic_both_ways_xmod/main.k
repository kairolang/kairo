// The generics of one module used at `void` by two others: each writes the
// same C++ for them, so a record one makes is the record the other reads.

import shapes::{
    Pair,
    Span,
    count,
    first,
}
import user::{
    paired,
    spanned,
}

fn main() -> i32 {
    var u: void
    var w: void
    var p: *void = &u
    var q: *void = &w
    if spanned(p) != 5 || count<void>(Span<void> { p: p, n: 2 }, u) != 2 {
        return 1
    }

    var a = paired(p, q)
    if a.p != q {
        return 2
    }

    a.aim(p)
    if a.p != p {
        return 3
    }

    var list: [*void] = [q, p]
    if first(list, u) != q {
        return 4
    }

    var i: i32 = 3
    var b      = Pair<i32>(1, &i)
    if *b.p != 3 || count(Span<i32> { p: &i, n: 9 }, 0) != 9 {
        return 5
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.d2
// RUN: rm -f %t.exe %t2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %kairo -O2 %s -o %t2.exe --cache-dir %t.d2
// RUN: %t2.exe
