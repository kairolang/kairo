// An `eval(maybe) fn` that is a free function is defined before the eval
// bindings that call it, as an `eval fn` is, and still runs as an ordinary
// call from run-time code.

import std::io

eval(maybe) fn pick(a: i32, b: i32, first: bool) -> i32 {
    if first {
        return a
    }

    return b
}

eval FIRST  = pick(7, 9, true)
eval SECOND = pick(7, 9, false)

fn main() -> i32 {
    var flag = FIRST == 7
    io::println(f"eval {FIRST} {SECOND}")
    io::println(f"run {pick(3, 4, flag)} {pick(5, 6, !flag)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: eval 7 9
// CHECK-NEXT: run 3 6
