// OperatorSemantics: `&`, `|`, `^` and `~` on `byte`, and their compound
// forms, give a byte (primitives.mdx, Byte). The value is that of the same
// operation on `u8`; a place is evaluated once.

import std::io::*

struct Cell { var v: byte }

/// Bumps the counter it is given: proves its place expression ran once.
fn next(n: *i32) -> usize {
    (*n) += 1
    return 0
}

fn main() -> i32 {
    var a:    byte = 0xF0
    var b:    byte = 0x3C
    var mask: byte = 0x0F
    var zero: byte = 0
    var b_and      = a & b
    var b_or       = a | b
    var b_xor      = a ^ b
    println(f"bin {b_and as u8} {b_or as u8} {b_xor as u8}") // BIN: bin 48 252 204
    println(f"not {(~a) as u8} {(~zero) as u8}")             // NOT: not 15 255
    println(f"lit {(a & mask) as u8} {(b | mask) as u8}")    // LIT: lit 0 63

    var c: byte = a
    c &= b
    var d = c as u8
    c |= mask
    var e = c as u8
    c ^= a
    println(f"cmp {d} {e} {c as u8}") // CMP: cmp 48 63 207

    var cell = Cell { v: 0xF0 }
    cell.v ^= b
    var calls: i32       = 0
    var arr:   [byte; 2] = [0xF0, 0x0F]
    arr[next(&calls)] |= mask
    arr[1] &= b
    println(f"place {cell.v as u8} {arr[0] as u8} {arr[1] as u8} {calls}") // PLACE: place 204 255 12 1
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefixes=BIN,NOT,LIT,CMP,PLACE
