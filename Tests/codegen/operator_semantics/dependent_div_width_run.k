// A division in a duck `<T: type>` body computes in the type of its operands
// when both have the same one, and in their common type when they differ, so
// `MIN / -1` wraps to `MIN` in a narrow type as it does outside a generic.

import std::io::println

@no_inline
fn <T: type> by_fixed(a: T, k: i8) -> i32 {
    return (a / k) as i32
}

@no_inline
fn <T: type> by_word(a: T, k: u16) -> i32 {
    return (a / k) as i32
}

@no_inline
fn <T: type> mixed(a: T, k: i32) -> i32 {
    return (a % k) as i32
}

@no_inline
fn <T: type> by_wide(a: T, k: i128) -> T {
    return a / k
}

fn main(argc: i32) -> i32 {
    var m = -argc as i8
    println(f"{by_fixed(i8::MIN, m)} {by_fixed(100i8, m)}")
    println(f"{by_word(65535u16, 2)}")
    println(f"{mixed(7u32, 4)} {mixed(-7i16, 4)}")
    println(f"{by_wide(i128::MIN, m as i128) == i128::MIN}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo -fduck-generics %s -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo -fduck-generics %s -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK:      -128 -100
// CHECK-NEXT: 32767
// CHECK-NEXT: 3 -3
// CHECK-NEXT: true
