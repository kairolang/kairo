// A runtime array whose elements are arrays, one and two levels deep: a
// local, rows, a static, a global, a parameter, in a closure and in a
// generator. Nothing else in the file holds an array in a generic type or
// behind a pointer.

import std::io

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

static shared: [[i32; 2]; len_of(3)]

fn second(n: usize, const a: [[i32; 2]; n]) -> i32 {
    return a[1][1]
}

fn put(n: usize, @inout a: [[i32; 2]; n]) {
    a[1][1] = 40
}

fn kept() -> i32 {
    static held: [[i32; 2]; len_of(2)]
    held[1][0] += 3
    return held[1][0]
}

fn pairs(n: usize) -> yield i32 {
    var a: [[i32; 2]; n]
    for var i: usize = 0; i < a.size(); ++i {
        a[i][1] = i as i32 + 1
        yield a[i][0] + a[i][1]
    }
}

fn main() -> i32 {
    var n                = len_of(3)
    var a: [[i32; 2]; n]
    a[2][1] = 5
    io::println(f"local {a.size()} {a[0][0]} {a[2][1]} {sizeof a}")
    put(n, &a)
    io::println(f"param {second(n, a)}")

    var deep: [[[i32; 2]; 2]; n]
    deep[2][1][0] = 8
    io::println(f"deep {deep[0][1][1]} {deep[2][1][0]}")
    var m                        = len_of(2)
    var rows: [[[i32; 2]; n]; m]
    rows[1][2][1] = 9
    io::println(f"rows {rows[0][2][1]} {rows[1][2][1]}")

    shared[2][0] = 6
    io::println(f"global {shared.size()} {shared[2][0]} {shared[1][1]}")
    kept()
    io::println(f"static {kept()}")
    var f = fn (k: usize) -> i32 {
        var c: [[i32; 2]; k]
        c[k - 1][1] = 11
        return c[k - 1][1] + c[0][0]
    }

    io::println(f"closure {f(n)}")
    var sum: i32 = 0
    for v in pairs(n) {
        sum += v
    }

    io::println(f"generator {sum}")
    return 0
}

// --- lit wiring ---
// REQUIRES: host-linux
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_stack_none.c -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_stack_hook.c -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      local 3 0 5 24
// CHECK-NEXT: param 40
// CHECK-NEXT: deep 0 8
// CHECK-NEXT: rows 0 9
// CHECK-NEXT: global 3 6 0
// CHECK-NEXT: static 6
// CHECK-NEXT: closure 11
// CHECK-NEXT: generator 6
