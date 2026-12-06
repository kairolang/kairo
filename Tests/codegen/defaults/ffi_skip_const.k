// A named argument may skip an imported C++ default that clang folds to a
// constant: the value is passed in its slot. Trailing defaults stay omitted.

ffi "c++" import "skip_defs.hh"

fn chk(c: bool) -> i32 {
    if c {
        return 1
    }

    return 0
}

fn main() -> i32 {
    var n = chk(ints(d: 1) == -3000000 + 70000 + 900 + 1)
    n += chk(ints(c: 2) == -3000000 + 70000 + 200)
    n += chk(ints(5, d: 4) == 5000000 + 70000 + 900 + 4)
    n += chk(floats(z: 1.0) == 75.0 - 25.0 + 1.0)
    n += chk(flags(z: 1) == 100 + 40 + 5 + 1)
    n += chk(flags(m: Mode::Read) == 100 + 40 + 3)
    n += chk(ptrs(z: 3) == 13)
    n += chk(calls(z: 2) == 80000 + 1000 + 2)
    var b = Box(b: 7)
    n += chk(b.v == 27)
    n += chk(b.get(b: 1) == 2700 + 40 + 1)
    n += chk(later(b: 3) == 13)
    n += chk(pick(b: 5) == 115)
    var h = Holder<i32>()
    n += chk(h.m(b: 9) == 69)
    // a trailing default is still left to C++, folded or not
    n += chk(nonconst() == 1)
    return n
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 14
