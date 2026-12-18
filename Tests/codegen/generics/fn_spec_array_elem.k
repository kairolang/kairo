// A parameter `[U; 2]` takes the raw array of an instance that binds U to an
// array, so a nested array passes to the primary and an explicit
// specialization at an array type argument matches it, inferred and written.

import std::io

fn <U> g(const x: [U; 2]) -> i32 { return 1 }
fn <> g<[i32; 2]>(const x: [[i32; 2]; 2]) -> i32 { return x[0][1] * 10 + x[1][0] }

fn <U> p(const x: [U; 2]) -> i32 { return x.size() as i32 }

fn <U> put(@inout x: [U; 2], n: i32) { }

fn main() -> i32 {
    var a: [i32; 2]      = [1, 2]
    var b: [[i32; 2]; 2] = [[1, 2], [3, 4]]
    var c: [[i32; 3]; 2] = [[1, 2, 3], [4, 5, 6]]
    put(&c, 1)
    std::println(f"{g(a)} {g(b)} {g(c)} {g<[i32; 2]>(b)} {p(a)} {p(b)} {p(c)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 1 23 1 23 2 2 2
