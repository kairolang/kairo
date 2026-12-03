// Two functions one macro invocation declares. Every token of an expansion
// is located at the invocation, so both declarations are written at one
// file position. The Sema agreement check tells them apart by name and by
// their order in the invocation, so a call clang bound to the sibling of
// the function Kairo chose is reported.
//
//
//
//
//
//
//
//
//
// The hidden --test-sema-agreement-swap=chosen:other tells the pass that
// Kairo bound every call of `chosen` to `other`.

import std::io::println

macro pair!(a, b) {
    fn a(x: i32) -> i32 { return x + 1 }
    fn b(x: i32) -> i32 { return x + 100 }
}

pair!(chosen, other)

fn main() -> i32 {
    println(f"{chosen(1)} {other(1)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: %kairo %s -fsema-agreement -o %t.exe --cache-dir %t.d --test-sema-agreement-swap=chosen:other 2>&1 | %FileCheck %s
// CHECK: macro_siblings.k:28:16: warning [I012W]: internal: clang resolved this call to '{{.*}}chosen(int)', but Kairo's Sema chose 'other'
