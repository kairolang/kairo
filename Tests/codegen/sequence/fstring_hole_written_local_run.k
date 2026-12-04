// The holes of an f-string run in order and each is read at its turn: a
// later hole that changes a value an earlier hole printed does not change
// that output (operators.mdx, "Evaluation order"). Here the later hole
// writes a plain local by name.
import std::io

fn main() -> i32 {
    var x = 1
    var s = f"{x}{({ x = 5; 2; })}{x}"
    io::println(f"assign: {s}")

    var n = 3
    var t = f"{n} {n++} {n}"
    io::println(f"increment: {t}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT: assign: 125
// OUT-NEXT: increment: 3 3 4
