// An unmarked argument of a call whose callee the instance picks: a local that
// only moves reaches the by-value overload beside an `@inout` one, as a class and
// as a `T`.
import std::io::println

class Q {
    pub var v: string = "abcdefghijklmnopqrstuvwxyz0123456789"

    fn Q(self) { }

    pub fn n(self) -> i32 {
        return 1
    }
}

fn pick(@inout x: Q, k: i32) -> i32 {
    return 2
}

fn pick(x: Q, k: i32) -> i32 {
    return 1
}

fn <T> any(@inout x: T, k: i32) -> i32 {
    return 2
}

fn <T> any(x: T, k: i32) -> i32 {
    return 1
}

fn <T: type> named(q: T) -> i32 {
    var d = Q()
    return pick(d, q.n())
}

fn <T: type> deduced(q: T, r: T) -> i32 {
    var y = q
    return any(y, r.n())
}

fn main() -> i32 {
    println(f"{named(Q())} {deduced(Q(), Q())}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -fduck-generics -o %t.exe
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --match-full-lines < %t.out
// CHECK: 1 1
