// `x in xs` on a value of a parameter whose bound declares `op in` calls the
// argument's own operator at each instance. `a ?? b` with a left side that is
// never null at any instance is `a`, and `b` is not evaluated.

interface Holds { fn op in(const self, x: i32) -> bool }

class Only impl Holds {
    var n: i32
    fn Only(self, n: i32) { self.n = n }
    fn op in(const self, x: i32) -> bool { return x == self.n }
}

class Below impl Holds {
    var n: i32
    fn Below(self, n: i32) { self.n = n }
    fn op in(const self, x: i32) -> bool { return x < self.n }
}

var calls: i32 = 0

fn <T> other(p: *T) -> *T {
    calls += 1
    return p
}

fn <T impl Holds> has(const xs: T, x: i32) -> bool = x in xs
fn <T> first(a: *T, b: *T) -> *T = a ?? other(b)

fn main() -> i32 {
    var only  = Only(3)
    var below = Below(3)
    if !has(only, 3) || has(only, 2) { return 1 }
    if has(below, 3) || !has(below, 2) { return 2 }

    var a = 4
    var b = 5
    if *first(&a, &b) != 4 || calls != 0 { return 3 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --allow-empty --implicit-check-not="error ["
// RUN: %t.exe
