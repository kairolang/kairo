// `|const *x|` is a pointer to a const x of the type x is declared with: the
// `const` goes behind the `*` of a pointer, around an array, and beside a
// qualifier x already has.

import std::io::println

fn main() -> i32 {
    var x        = 5
    var y        = 6
    var *p       = &x
    var via_ptr  = fn ()|const *p| -> i32 { return **p }
    p = &y
    println(f"pointer: {via_ptr()}")

    var a: [i32; 4] = [1, 2, 3, 4]
    var via_arr     = fn ()|const *a| -> i32 { return (*a)[2] }
    a[2] = 30
    println(f"array: {via_arr()}")

    var q: [*i32; 2] = [&x, &y]
    var via_ptrs     = fn ()|const *q| -> i32 { return *(*q)[1] }
    y = 60
    println(f"pointers: {via_ptrs()}")

    var v: volatile i64 = 7
    var via_vol         = fn ()|const *v| -> i64 { return *v }
    v = 70
    println(f"volatile: {via_vol()}")

    const c     = 8
    var via_con = fn ()|const *c| -> i32 { return *c }
    println(f"const: {via_con()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines < %t.out
// OUT:      pointer: 6
// OUT-NEXT: array: 30
// OUT-NEXT: pointers: 60
// OUT-NEXT: volatile: 70
// OUT-NEXT: const: 8
