// string meets ToString like the primitives: `x as string` on a string is a
// copy, so one ToString bound takes a pack of strings and numbers, and the
// source string is still readable after the cast.
import std::io::println

fn <T impl ToString> text(const v: T) -> string = v as string

fn line(const s: string) {
    println(s)
}

fn <...T> show(...args: T) requires T impl ToString {
    for arg in args {
        line(arg as string)
    }
}

fn main() -> i32 {
    var s = "abc"
    show(1, "two", 3.5, s.copy())
    println(text("x") + text(7) + text(s) + s)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      1
// CHECK-NEXT: two
// CHECK-NEXT: 3.5
// CHECK-NEXT: abc
// CHECK-NEXT: x7abcabc
