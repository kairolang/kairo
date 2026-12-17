// A nullable length proven non-null is its value where an array's extent is
// written: the length of a declared type, the count of `[x; n]`, and
// `sizeof` / `alignof` over an array type. Each prints what the same code
// prints for a plain `usize`; a null takes the path that does not build the
// array.

import std::io::println

fn declared(n: usize?) -> usize {
    if n? {
        var a: [i32; n] = [7; n]
        var t: usize    = 0
        for x in a {
            t += x as usize
        }

        return a.size() * 100 + t
    }

    return 0
}

fn repeat(n: usize?) -> usize {
    if not n? {
        return 0
    }

    var b        = [2; n]
    var t: usize = 0
    for x in b {
        t += x as usize
    }

    return b.size() * 100 + t
}

fn measure(n: usize?) -> usize {
    if n? {
        return sizeof [i32; n] * 100 + alignof [i32; n]
    }

    return 0
}

fn chained(n: usize?) -> usize {
    if n? and n > 2 {
        return sizeof [u16; n]
    }

    return 1
}

fn main() -> i32 {
    println(f"{declared(4)} {declared(null)}")
    println(f"{repeat(3)} {repeat(null)}")
    println(f"{measure(5)} {measure(null)}")
    println(f"{chained(6)} {chained(2)} {chained(null)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      428 0
// CHECK-NEXT: 306 0
// CHECK-NEXT: 2004 0
// CHECK-NEXT: 12 1 1
