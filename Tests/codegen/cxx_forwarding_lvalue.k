// A call of a C++ template that hands back its forwarding reference `S&&`
// is the lvalue C++ makes of a variable argument ([temp.deduct.call]/3: S
// is `U&`, `S&&` collapses to `U&`): a place that can be assigned through,
// bound to a C++ `T&` with `&`, and whose address is the variable's. A
// function returning `S` by value returns the same reference. Copying it
// copies; the variable is never moved, a move-only one included.

ffi "c++" import "cxx_forwarding_lvalue.h"

fn main() -> i32 {
    var c = Cp()
    idf(c).v = 5   // c.v: 5
    bump(&idf(c))  // 15
    var r = idf(c) // a copy
    r.v = 0
    var *p = &idv(c) // c itself
    p->v += 1        // 16
    var m = Mv()
    bump_mv(&idf(m))            // m.v: 12, m is borrowed, not moved
    m.v += 1                    // 13
    return c.v + m.v + r.v - 29 // 16 + 13 + 0 - 29
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error ["
// RUN: %t.exe
