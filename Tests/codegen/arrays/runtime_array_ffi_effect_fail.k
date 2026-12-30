// An argument after the array changes the global its extent reads: the array is
// too short for the length the function would read, so the call stops before the
// function is entered.

import std::io

var size: usize = 2

@no_inline
fn resize(n: usize) -> i32 {
    size = n
    return 7
}

ffi "c" fn of_global(const a: [i32; size], k: i32) -> i32 {
    io::println("called")
    return k
}

fn main() -> i32 {
    var a = [1, 2]
    return of_global(a, resize(5))
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: not --crash %t.exe 2>&1 | %FileCheck %s --implicit-check-not=called
// CHECK: argument has length 2, but parameter 'a' needs length 5
