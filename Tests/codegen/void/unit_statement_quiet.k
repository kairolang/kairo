// The unit value is the point of `void`: a `()` statement and a `void` local
// named as a statement are legal and mean nothing, so neither Sema (SC268W)
// nor the backend (unused value) warns. The last statement of a statement
// expression is its value and stays.

fn f() { }

fn main() -> i32 {
    ()
    var v = f()
    v
    (v)
    var w = ({ f(); () })
    w
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.o
// RUN: %kairo %s -c -o %t.o 2>&1 | %FileCheck %s --allow-empty --implicit-check-not="warning [" --implicit-check-not="error ["
// RUN: test -s %t.o
