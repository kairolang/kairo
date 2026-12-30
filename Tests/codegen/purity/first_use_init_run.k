// The initializer of a `static` or `thread` local, and of a `thread`
// variable of a file, runs at the first use. A function that makes that use
// is called even when its result is not read, and the value it kept is what
// every later call gives.

import std::io::println

var g    = 1
var made = 0
fn start() -> i32 {
    made += 1
    return g
}

thread late: i32 = start()

@no_inline
fn kept() -> i32 {
    static x: i32 = g
    return x
}

@no_inline
fn kept_by_thread() -> i32 {
    thread x: i32 = g
    return x
}

@no_inline
fn reads_late() -> i32 {
    return late
}

fn main() -> i32 {
    kept()
    kept_by_thread()
    reads_late()
    println(f"made {made}")
    g = 2
    println(f"{kept()} {kept_by_thread()} {reads_late()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK:      made 1
// CHECK-NEXT: 1 1 1
