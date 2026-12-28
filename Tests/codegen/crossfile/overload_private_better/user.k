// An overload the caller may not name does not take the call from one it may,
// even where it is better on an argument; inside its own class it does. Each
// failing check returns its number.

import self::lib::*

fn main() -> i32 {
    var n: i32 = 1
    var b      = Box()
    if b.m(n, n) != 2 {
        return 1
    }

    if Box(n, n).tag != 2 {
        return 2
    }

    var f = fn () -> i32 { return b.m(n, n) }
    if f() != 2 {
        return 3
    }

    if b.inside(n) != 1 {
        return 4
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
