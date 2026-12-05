// Nothing to report means nothing on stderr, on every host: tests compare
// stderr byte for byte (`test ! -s`, cmp against a clean run). Covers the
// compiler's own start-up (a clean --type-check-only, --version) and the
// runtime's start-up in a program it builds, both of which run before main.

import std::io::println

fn main() -> i32 {
    println("ok")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s --type-check-only 2> %t.tc.err
// RUN: test ! -s %t.tc.err
// RUN: %kairo --version > %t.ver.out 2> %t.ver.err
// RUN: test ! -s %t.ver.err
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out 2> %t.run.err
// RUN: test ! -s %t.run.err
// RUN: %FileCheck %s --input-file=%t.out
// CHECK: ok
