// What the instances of a map reach needs the extension scope of `i32`, and
// the scope is written whole in every unit that needs it: the bodies of its
// members name results with a panic set. This program names none of them, and
// their type ids are written in it all the same
struct <T> S {
    var m: {i32: T}
}

var s: S<i32>

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
