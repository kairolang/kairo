// `todo!(msg)` crashes like `crash!(msg)`: the message and a newline on
// stderr, then SIGABRT (134). It returns `!`, so a function returning a
// value may end in it with no `return`, and it needs no `panic` specifier.
// A macro inside the message expands first.

import std::io::println

macro what!() { "implement config parsing" }

fn parse(ready: bool) -> i32 {
    if ready {
        return 1
    }

    todo!(what!())
}

fn main() -> i32 {
    println(f"ready {parse(true)}")
    var n = parse(false)
    println(f"not reached {n}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out 2> %t.err; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines < %t.out
// RUN: %FileCheck %s --check-prefix=ERR --match-full-lines < %t.err
// OUT: ready 1
// OUT-NOT: not reached
// ERR: implement config parsing
