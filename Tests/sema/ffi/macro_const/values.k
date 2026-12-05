// Object-like C macros read as integer constants with C's rules on an LP64
// target: each literal's radix and suffix, unary minus, unsigned wrap, the
// usual arithmetic conversions, casts through a typedef, enumerators, a
// conditional, a comparison (an int), a character constant, and names
// defined after the macro that reads them. Each value is printed through an
// f-string hole, so it is the program's own arithmetic that is checked.

ffi "c" import "values.h"

import std::io::println

fn main() -> i32 {
    println(f"{DEC!} {HEX!} {OCT!} {NEG!} {UMAX!}")
    println(f"{LMAX!} {LLMIN!}")
    println(f"{SHIFT!} {MASK!} {CHR!} {TERN!} {CMP!}")
    println(f"{NESTED!} {NARROW!} {WRAP!} {ENUMV!} {TYPED!} {LATER!}")
    // a negative value is the negation of its magnitude, so it nests
    println(f"{-NEG!} {NEG! * NEG!}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-x86_64, host-linux
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 42 255 8 -5 4294967295
// CHECK-NEXT: 9223372036854775807 -9223372036854775808
// CHECK-NEXT: 16 4294967295 65 7 1
// CHECK-NEXT: 297 44 4294967295 20 4294967295 42
// CHECK-NEXT: 5 25
