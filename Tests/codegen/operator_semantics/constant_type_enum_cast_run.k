// A cast to a closed enum is checked against the value the operand has in its
// type: 100i8 + 100i8 is -56, which no variant has. An 'eval' casts a
// constant that is declared after it.

import std::io::println

enum Size { Small = 1, Medium = 200, Large = 100000 }

enum Two { Zero = 0, One = 1, Big = 256 }

eval FIRST: Size = STEP as Size
eval STEP: u32 = 100 + 100

// The sum is 0 in its type. That is a variant, as the exact 256 is.
eval WRAPPED: Two = (255u8 + 1u8) as Two

@no_inline
fn made() -> Size {
    return (100i8 + 100i8) as Size
}

fn main() -> i32 {
    println(f"first {FIRST as i32} {WRAPPED as i32}")
    println(f"{made() as i32} not reached")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe > %t.out 2>&1; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not=reached
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe > %t.o2.out 2>&1; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.o2.out --implicit-check-not=reached
// CHECK-DAG: first 200 0
// CHECK-DAG: the value is no variant of the closed enum 'Size'
