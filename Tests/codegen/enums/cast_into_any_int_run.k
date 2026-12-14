// Into a closed plain enum without `derives` any integer type goes in, wider
// or narrower than the word the compiler picked, and the run-time check
// compares the full value: 257 from a u64 is no Color (it is not read as 1),
// and 160 from a u8 is no Mid (4000 wrapped to 8 bits is 160, never a match).
// An operand narrower than the word cannot hold a value it cannot spell.

import std::io::println

enum Color { Red, Green, Blue }
enum Mid { A = 1, B = 4000 }

fn from_u64(v: u64) -> Color = v as Color
fn from_i8(v: i8) -> Color = v as Color
fn from_i32(v: i32) -> Color = v as Color
fn mid_u8(v: u8) -> Mid = v as Mid
fn mid_i64(v: i64) -> Mid = v as Mid

fn main() -> i32 {
    var r = 0
    if (from_u64(2) == .Blue) && (from_i8(1) == .Green) && (from_i32(0) == .Red) { r += 1 }
    if (mid_u8(1) == .A) && (mid_i64(4000) == .B) { r += 2 }
    println(f"ok {r}")
    println("before")
    eval if defined!(WIDE) {
        var bad = from_u64(257)
        println(f"not reached {bad as u8}")
    }
    eval if defined!(NARROW) {
        var bad = mid_u8(160)
        println(f"not reached {bad as u16}")
    }
    eval if defined!(NEG) {
        var bad = from_i8(-1)
        println(f"not reached {bad as u8}")
    }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe %t.w.exe %t.n.exe %t.g.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=OK --match-full-lines
// RUN: %kairo %s -DWIDE -o %t.w.exe
// RUN: %t.w.exe > %t.w.out 2> %t.w.err; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=WIDE --match-full-lines < %t.w.err
// RUN: %kairo %s -DNARROW -o %t.n.exe
// RUN: %t.n.exe > %t.n.out 2> %t.n.err; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=NARROW --match-full-lines < %t.n.err
// RUN: %kairo %s -DNEG -o %t.g.exe
// RUN: %t.g.exe > %t.g.out 2> %t.g.err; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=NEG --match-full-lines < %t.g.err
// RUN: cat %t.w.out %t.n.out %t.g.out | %FileCheck %s --check-prefix=NOTREACHED
// OK:      ok 3
// OK-NEXT: before
// WIDE:    v as Color: the value is no variant of the closed enum 'Color' at {{.*}}cast_into_any_int_run.k:12:32
// NARROW:  v as Mid: the value is no variant of the closed enum 'Mid' at {{.*}}cast_into_any_int_run.k:15:27
// NEG:     v as Color: the value is no variant of the closed enum 'Color' at {{.*}}cast_into_any_int_run.k:13:30
// NOTREACHED-NOT: not reached
