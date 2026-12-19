// A generic `eval(maybe) fn`, called with its type written and inferred, in an
// eval binding and from run-time code.

import std::io

eval(maybe) fn <T> pick(a: T, b: T, first: bool) -> T {
    if first {
        return a
    }

    return b
}

eval WRITTEN  = pick<i32>(7, 9, true)
eval INFERRED = pick(7, 9, false)
eval WIDE     = pick<i64>(1, 2, false)

fn <T> run_time(a: T, b: T, first: bool) -> T {
    return pick(a, b, first)
}

fn main() -> i32 {
    var flag = WRITTEN == 7
    io::println(f"eval {WRITTEN} {INFERRED} {WIDE}")
    io::println(f"run {pick<i32>(3, 4, flag)} {pick(5, 6, !flag)} {run_time<i64>(8, 9, flag)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: eval 7 9 2
// CHECK-NEXT: run 3 6 8
