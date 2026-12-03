// `crash!(msg)` calls the builtin crash_with whatever is in scope at the
// use: a user function `crash_with` that returns, or a local of that name,
// never takes the call. The path still ends at `crash!`, so a function
// returning a value needs no `return` after it, in a generic body too. A
// file's own `macro crash!` still shadows the builtin. At run time the
// message and a newline go to stderr, then SIGABRT (134).

import std::io::println

fn crash_with(msg: string) {
    println(f"user crash_with: {msg}")
}

fn checked(n: i32) -> i32 {
    if n > 0 {
        return n
    }

    crash!(f"bad n {n}")
}

fn <T> pick(x: T, ok: bool) -> T {
    if ok {
        return x
    }

    crash!("pick refused")
}

module shadow {
    macro crash!() { 7 }

    fn own() -> i32 {
        return crash!()
    }
}

fn main() -> i32 {
    println(f"checked {checked(1)}")
    println(f"pick {pick(2, true)}")
    println(f"own {shadow::own()}")
    var crash_with = 3
    println(f"local {crash_with}")
    var n = checked(-crash_with)
    println(f"not reached {n}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out 2> %t.err; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines < %t.out
// RUN: %FileCheck %s --check-prefix=ERR --match-full-lines < %t.err
// OUT: checked 1
// OUT-NEXT: pick 2
// OUT-NEXT: own 7
// OUT-NEXT: local 3
// OUT-NOT: user crash_with
// OUT-NOT: not reached
// ERR: bad n -3
