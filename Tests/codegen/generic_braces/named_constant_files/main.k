// The constants of another file as arms with an operator around them, in braces of a
// generic body: of the file itself, and a static member of a struct, of a nested one, of
// a generic one and of a class. The field is wider in the specialization, and takes the
// number both types come to.

import Lb::Consts::{
    COUNT_AFTER,
    Counted,
    FIXED,
    HALF,
    Shared,
    Unit,
}
import Lb::Consts as consts
import std::io::println

struct <T> Pair { var v: T; var a: f32; var b: f32; var c: f32 }
struct <T> Pair<*T> { var v: *T; var a: f64; var b: f64; var c: f64 }

fn <T> build(t: T, b: bool, q: i32) -> Pair<T> {
    return Pair<T> {
        v: t,
        a: 1.5 + (if b => HALF else => 0.25),
        b: (match q { case 1 => FIXED default => 0.25 }) + 1.5,
        c: 1.5 + (if b => Unit::PART else => 0.25),
    }
}

struct <T> Whole { var v: T; var a: i32; var b: i32; var c: i32; var d: i32 }
struct <T> Whole<*T> { var v: *T; var a: i64; var b: i64; var c: i64; var d: i64 }

fn <T> members(t: T, b: bool, q: i32) -> Whole<T> {
    return Whole<T> {
        v: t,
        a: 1 + (if b => Unit::COUNT else => 3),
        b: (match q { case 1 => Unit::Inner::COUNT default => 3 }) + 1,
        c: 1 + (if b => Shared<i32>::COUNT else => 3),
        d: 1 + (if b => Counted::COUNT else => 3),
    }
}

fn <T> worked(t: T, b: bool, q: i32) -> Whole<T> {
    return Whole<T> {
        v: t,
        a: 1 + (if b => Unit::COUNT * 2 else => 3),
        b: (match q { case 1 => -Unit::COUNT default => 3 }) + 1,
        c: 1 + (if b => (Unit::COUNT as i32) else => 3),
        d: 1 + (if b => Unit::NEXT else => 3),
    }
}

fn <T> through(t: T, b: bool, q: i32) -> Whole<T> {
    return Whole<T> {
        v: t,
        a: 1 + (if b => consts::Unit::COUNT else => 3),
        b: (match q { case 1 => consts::COUNT_AFTER default => 3 }) + 1,
        c: 1 + (if b => COUNT_AFTER else => 3),
        d: 1 + (if b => consts::Shared<T>::COUNT else => 3),
    }
}

fn <T> fraction(t: T, b: bool, q: i32) -> Pair<T> {
    return Pair<T> {
        v: t,
        a: 1.5 + (if b => Unit::HELD else => 0.25),
        b: (match q { case 1 => Unit::HELD default => 0.25 }) + 1.5,
        c: 1.5 + (if b => consts::Unit::HELD else => 0.25),
    }
}

fn main() -> i32 {
    var y: i32 = 3
    var p      = build(&y, true, 1)
    var q      = build(&y, false, 2)
    println(f"first {p.a} {p.b} {p.c}")
    println(f"second {q.a} {q.b} {q.c}")
    for i in 1..=2 {
        var m = members(&y, i == 1, i)
        println(f"members {m.a} {m.b} {m.c} {m.d}")
        var w = worked(&y, i == 1, i)
        println(f"worked {w.a} {w.b} {w.c} {w.d}")
        var h = through(&y, i == 1, i)
        println(f"through {h.a} {h.b} {h.c} {h.d}")
        var f = fraction(&y, i == 1, i)
        println(f"fraction {f.a} {f.b} {f.c}")
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      first 2 2 2
// OUT-NEXT: second 1.75 1.75 1.75
// OUT-NEXT: members 7 7 7 7
// OUT-NEXT: worked 13 -5 7 7
// OUT-NEXT: through 7 7 7 7
// OUT-NEXT: fraction 2 2 2
// OUT-NEXT: members 4 4 4 4
// OUT-NEXT: worked 4 4 4 4
// OUT-NEXT: through 4 4 4 4
// OUT-NEXT: fraction 1.75 1.75 1.75
