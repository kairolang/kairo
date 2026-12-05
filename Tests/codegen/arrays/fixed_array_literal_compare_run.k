// `==` and `!=` between a fixed array and a list literal compare elements,
// with the literal on either side: the literal takes the array's type and
// both operands are viewed as slices. The literal is a temporary array, so
// its view points into storage alive for the comparison. Covers a concrete
// body, a generic body, a const array and records with their own `op ==`.
// Two named arrays compare the same way, and so does an array field of a
// temporary (`mk().arr`), compared or passed as a slice argument.

import std::io

struct P {
    var x: i32

    pub fn op ==(const self, const o: P) -> bool {
        return self.x == o.x
    }
}

const K: [i32; 3] = [1, 2, 3]

struct S {
    var arr: [i32; 2]
}

fn mk() -> S {
    return S { arr: [1, 2] }
}

fn sum(xs: [const i32;]) -> i32 {
    var t: i32 = 0
    for x in xs {
        t += x
    }

    return t
}

fn <T impl Eq> pair(const a: [T; 2], x: T, y: T) -> bool {
    return a == [x, y]
}

fn <T impl Eq> rpair(const a: [T; 2], x: T, y: T) -> bool {
    return [x, y] != a
}

fn main() {
    var a: [i32; 2] = [1, 2]
    var b: [i32; 2] = [1, 2]
    var c: [i32; 2] = [2, 1]
    io::println(f"named {a == b} {a == c} {a != b} {a != c}")
    io::println(f"lhs {a == [1, 2]} {a == [2, 1]} {a != [1, 2]} {a != [2, 1]}")
    io::println(f"rhs {[1, 2] == a} {[2, 1] == a} {[1, 2] != a} {[2, 1] != a}")
    var ps: [P; 2] = [P { x: 1 }, P { x: 2 }]
    var qs: [P; 2] = [P { x: 1 }, P { x: 2 }]
    io::println(
        f"record {ps == qs} {ps == [P { x: 1 }, P { x: 2 }]} {ps != [P { x: 1 }, P { x: 3 }]}",
    )

    var k: [i32; 3] = [1, 2, 3]
    io::println(f"const {K == k} {K == [1, 2, 3]} {[1, 2, 4] == K}")
    io::println(
        f"generic {pair(a, 1, 2)} {pair(a, 2, 1)} {rpair(a, 1, 2)} {rpair(a, 2, 1)}",
    )

    io::println(
        f"temp {mk().arr == a} {mk().arr != c} {a == mk().arr} {sum(mk().arr)}",
    )
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --match-full-lines < %t.out
// CHECK:      named true false false true
// CHECK-NEXT: lhs true false false true
// CHECK-NEXT: rhs true false false true
// CHECK-NEXT: record true true true
// CHECK-NEXT: const true true false
// CHECK-NEXT: generic true false false true
// CHECK-NEXT: temp true true true 3
