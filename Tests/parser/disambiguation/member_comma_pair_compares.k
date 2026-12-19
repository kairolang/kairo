// A `<` after a member has no verdict and is read as generic arguments only
// on speculation. In a call's argument list, `g(x.f < 1, y.f > (2))` is two
// comparison arguments, not the call `x.f<1, y.f>(2)`: the second element of
// that list would be a member access, which is no eval constant.

struct S {
    var f: i32
}

fn g(a: bool, b: bool) -> i32 {
    if a and b { return 1 }
    return 0
}

fn pair(x: S, y: S, k: i32) -> i32 {
    return g(x.f < 1, y.f > (k + 1))
}

fn ident_led(a: i32, y: S) -> i32 {
    return g(a < 1, y.f > (2))
}

fn main() -> i32 {
    var lo = S { f: 0 }
    var hi = S { f: 5 }
    var r  = 0
    r += pair(lo, hi, 2)       // 0 < 1 and 5 > 3
    r += pair(hi, hi, 2) * 2   // 5 < 1 is false
    r += ident_led(0, hi) * 4  // 0 < 1 and 5 > 2
    return r                   // 5
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 5
