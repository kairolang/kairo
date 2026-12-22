// A closure declared panic(...) reaches every kind of fn type in a generic
// function with its set: a parameter written fn(..) panic(..), a local with
// a written type, a call under try, and a set of two types.
import std::io
import sys::error::*

struct Full {
    var code: i32
}

fn <T> apply(f: fn(T, bool) panic(NotFound) -> T, v: T, bad: bool) panic(NotFound) -> T {
    return f(v, bad)
}

fn <T> passed(v: T, bad: bool) panic(NotFound) -> T {
    return apply(fn (x: T, fail: bool) panic(NotFound) -> T {
        if fail {
            panic NotFound()
        }

        return x
    }, v, bad)
}

fn <T> written(v: T, bad: bool) panic(NotFound) -> T {
    var give: fn(T, bool) panic(NotFound) -> T = fn (x: T, fail: bool) panic(NotFound) -> T {
        if fail {
            panic NotFound()
        }

        return x
    }

    return give(v, bad)
}

fn <T> caught(v: T, other: T, bad: bool) -> T {
    var give = fn (x: T, fail: bool) panic(NotFound) -> T {
        if fail {
            panic NotFound()
        }

        return x
    }

    return try give(v, bad) catch => other
}

fn <T> either(v: T, which: i32) -> i32 {
    var give = fn (x: T, k: i32) panic(NotFound, Full) -> T {
        if k == 1 {
            panic NotFound()
        }

        if k == 2 {
            panic Full { code: k }
        }

        return x
    }

    try {
        give(v, which)
    } catch e: NotFound {
        return 1
    } catch e: Full {
        return e.code
    }

    return 0
}

fn main() -> i32 {
    var a = try passed(4, false) catch => 0
    var b = try passed(5, true) catch => 50
    var c = try written(6, false) catch => 0
    var d = try written(7, true) catch => 70
    io::println(f"{a} {b} {c} {d}")
    io::println(f"{caught(8, 0, false)} {caught(9, 90, true)}")
    io::println(f"{either(1, 0)} {either(1, 1)} {either(1, 2)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 4 50 6 70
// CHECK-NEXT: 8 90
// CHECK-NEXT: 0 1 2
