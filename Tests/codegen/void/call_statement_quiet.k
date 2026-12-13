// A `void` call that is a whole statement stays one through `unsafe` and
// parentheses: no unit value is made for it, so the backend has no unused
// result to warn about. Its value used elsewhere still gets the unit.

fn drop_it(p: unsafe *i32) unsafe {
    unsafe { *p = 0 }
}

fn touch() { }

fn main() -> i32 {
    var x: i32 = 1
    unsafe drop_it(unsafe &x)
    (touch())
    var u = touch()
    return x
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.o
// RUN: %kairo %s -c -o %t.o 2>&1 | %FileCheck %s --allow-empty --implicit-check-not="warning [" --implicit-check-not="error ["
// RUN: test -s %t.o
