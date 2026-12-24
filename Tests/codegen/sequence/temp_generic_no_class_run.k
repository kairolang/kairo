// A generic body binds a value of its parameter's type ahead of the literal
// that takes it, to keep the order written, and moves the local on, in a file
// that declares no class and has no generic by-value parameter. Whether the
// move ends the local is still the instance's to say.

import std::io::println

struct <T> Two {
    var a: T
    var b: T
}

var turn: i32 = 0

fn number() -> i32 {
    turn += 1
    return turn
}

/// Long enough for a buffer of its own.
fn text() -> string {
    turn += 1
    return f"{turn} is the number this heap string starts with"
}

fn <T> swapped(make: *const fn() -> T) -> Two<T> {
    return Two<T> { b: (*make)(), a: (*make)() }
}

fn main() -> i32 {
    var n: fn() -> i32 = number
    var i              = swapped(&n)
    if i.b != 1 || i.a != 2 {
        println(f"numbers: {i.a}, {i.b}")
        return 1
    }

    turn = 0
    var t: fn() -> string = text
    var s                 = swapped(&t)
    if !s.b.starts_with("1 is the number") || !s.a.starts_with("2 is the number") {
        println(f"strings: {s.a}, {s.b}")
        return 2
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
