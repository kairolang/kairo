// A constant shift count, and one kept below a constant by '&' or '%', has the
// value its type holds: past the width it is taken modulo the width.

import std::io::println

@no_inline
fn left(x: u32) -> u32 {
    return x << (300u32 - ((255u8 + 41u8) as u32))
}

@no_inline
fn right(x: u64) -> u64 {
    return x >> (300u32 - ((255u8 + 41u8) as u32))
}

@no_inline
fn masked(x: u32, n: u32) -> u32 {
    return x << (n & (300u32 - ((255u8 + 41u8) as u32)))
}

@no_inline
fn masked_left(x: u32, n: u32) -> u32 {
    return x << ((300u32 - ((255u8 + 41u8) as u32)) & n)
}

@no_inline
fn modulo(x: u32, n: u32) -> u32 {
    return x << (n % (300u32 - ((255u8 + 41u8) as u32)))
}

@no_inline
fn sum_modulo(xs: *[u32; 64], n: u32) -> u32 {
    var s: u32 = 0
    for i in 0usize..64 {
        s += (*xs)[i] << ((n + (i as u32)) % (300u32 - ((255u8 + 41u8) as u32)))
    }

    return s
}

@no_inline
fn sum(xs: *[u32; 64], n: u32) -> u32 {
    var s: u32 = 0
    for i in 0usize..64 {
        s += (*xs)[i] << ((n + (i as u32)) & (300u32 - ((255u8 + 41u8) as u32)))
    }

    return s
}

fn main() -> i32 {
    var ones: [u32; 64] = [1; 64]
    println(f"shift {left(3)} {right(4096)}")
    println(f"and {masked(3, 260)} {masked_left(3, 260)} {sum(&ones, 256)}")
    println(f"rem {modulo(3, 259)} {sum_modulo(&ones, 30)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK: shift 48 256
// CHECK-NEXT: and 48 48 544
// CHECK-NEXT: rem 24 4294967294
