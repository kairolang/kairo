// A loop whose constant start wraps in its type begins at the wrapped value: a
// shift by its variable keeps its mask, and an index by it is checked.

import std::io::println

@no_inline
fn first_shift(x: u32) -> u32 {
    var r: u32 = 0
    for i in (100i8 + 100i8)..32i8 {
        r = x << i
        break
    }

    return r
}

@no_inline
fn first_item(xs: *[i32; 100]) -> i32 {
    var r: i32 = 0
    for i in (100i8 + 100i8)..100i8 {
        r = (*xs)[i]
        break
    }

    return r
}

fn main() -> i32 {
    println(f"shift {first_shift(1)}")
    var xs: [i32; 100] = [7; 100]
    println(f"{first_item(&xs)} not reached")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe > %t.out 2>&1; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not=reached
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe > %t.o2.out 2>&1; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.o2.out --implicit-check-not=reached
// CHECK-DAG: shift 256
// CHECK-DAG: index -56 is out of bounds for length 100
