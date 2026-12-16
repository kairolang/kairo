// A specialization at a fixed array takes its parameter as the primary does:
// `const x: U` and `@inout x: U`, flat and nested, called inferred and
// written, beside other uses of the array in the body.

import std::io

fn <U> f(const x: U) -> i32 { return 0 }
fn <> f<[i32; 3]>(const x: [i32; 3]) -> i32 {
    var t = 0
    for v in x { t += v }
    var p = &x[1]
    return t * 10 + x[2] + *p + (x.size() as i32) + raw(x)
}

fn <> f<[[i32; 2]; 2]>(const x: [[i32; 2]; 2]) -> i32 { return x[0][1] * 10 + x[1][0] }
fn <> f<[*i32; 1]>(const x: [*i32; 1]) -> i32 { return *x[0] }

fn raw(const x: [i32; 3]) -> i32 { return x[0] * 100 }

fn <U> put(@inout x: U, n: i32) { }
fn <> put<[i32; 3]>(@inout x: [i32; 3], n: i32) { x[1] = n }

// The array is the primary's own: passed as any array is.
fn <U> g(const x: [U; 2], const y: U) -> i32 { return 0 }
fn <> g<i32>(const x: [i32; 2], const y: i32) -> i32 { return x[0] + x[1] + y }

fn <U> through(const x: U) -> i32 { return f(x) }

fn main() -> i32 {
    var a: [i32; 3] = [1, 2, 3]
    var n = [[1, 2], [3, 4]]
    var k = 8
    var q: [*i32; 1] = [&k]
    std::println(f"{f(a)} {f<[i32; 3]>(a)} {through(a)} {f(n)} {f(q)} {f(1)}")
    put(&a, 7)
    std::println(f"{a[0]} {a[1]} {a[2]} {g([4, 5], 6)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 168 168 168 23 8 0
// CHECK-NEXT: 1 7 3 15
