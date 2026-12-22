// An `&` that marks an @inout argument takes no address, so it stays legal on
// a runtime array, as a method call, a loop over it and the address of one of
// its elements do. The void element takes no storage and counts the same.
import std::io

fn set(n: usize, @inout a: [i32; n]) {
    a[0] = 7
}

fn count(n: usize, @inout v: [void; n]) -> usize {
    return v.size()
}

fn main() -> i32 {
    var n: usize = 3
    var a: [i32; n]
    set(n, &a)
    var e = &a[0]
    var sum: i32 = 0
    for x in a {
        sum += x
    }

    var v: [void; n]
    var seen: usize = 0
    for _ in v {
        seen += 1
    }

    io::println(f"{*e} {sum} {a.size()} {count(n, &v)} {seen}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 7 7 3 3 3
