// `unreachable!()` with no message writes `entered unreachable code` and its
// file:line:col to stderr, then dies of SIGABRT (134). Bare `unreachable!` (no
// parentheses) is the same call. `unreachable_unchecked!` on a path that is
// never taken compiles and leaves the program alone.

import std::io::println

fn sign(x: i32) -> i32 {
    if x > 0 {
        return 1
    }

    if x < 0 {
        return -1
    }

    if x == 0 {
        return 0
    }

    unreachable_unchecked!
}

fn pick(k: i32) -> i32 {
    if k == 0 {
        return 10
    }

    if k == 1 {
        unreachable!
    }

    unreachable!()
}

fn main() -> i32 {
    println(f"sign {sign(-4)} {sign(0)} {sign(9)}")
    println(f"pick {pick(0)}")
    println(f"after {pick(2)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out 2> %t.err; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines < %t.out
// RUN: %FileCheck %s --check-prefix=ERR --match-full-lines < %t.err
// OUT: sign -1 0 1
// OUT-NEXT: pick 10
// OUT-NOT: after
// ERR: entered unreachable code ({{.*}}unreachable_crash.k:33:5)
