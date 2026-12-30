// Numbers a generic body gives the fields of an aggregate, where a
// specialization of the same field types has a constructor: a division, a block
// with statements, a `match` and an `if` of blocks, and arithmetic on types
// narrower than i32, each into a field of the value's own type.

import std::io::println

struct <T> S {
    var a: i8  = 0
    var b: u8  = 0
    var c: f16 = 0.0
    var d: f32 = 0.0
    var e: i16 = 0
    var f: i32 = 0
    var g: f64 = 0.0
}

struct <T> S<*T> {
    var a: i8  = 0
    var b: u8  = 0
    var c: f16 = 0.0
    var d: f32 = 0.0
    var e: i16 = 0
    var f: i32 = 0
    var g: f64 = 0.0
    fn S(self, n: i32) { }
}

fn side(n: i32) -> i32 {
    return n
}

fn <T> divided(t: T) -> S<T> {
    return S<T> {
        a: 100 % (4 + 3),
        b: 1 << 7,
        c: 1.0 / (3 - 1),
        d: 7 / (3 - 1),
        e: 5 - 6,
        f: 100 / (0 - 7),
        g: 1 / (1 + 1),
    }
}

fn <T> typed(t: T, x: i8, y: u8, z: i16, h: f16) -> S<T> {
    return S<T> { a: x + x, b: y / 3, c: h * h, d: 0.5, e: -z, f: 1, g: 2.0 }
}

fn <T> blocks(t: T) -> S<T> {
    return S<T> {
        a: ({ side(1); 5 }),
        b: ({ side(1); 200 }),
        c: ({ side(1); 0.5 }),
        d: ({ side(1); 0.1 + 0.2 }),
        e: ({ side(1); 4 - 6 }),
        f: ({ side(1); 70000 }),
        g: ({ side(1); 1.0 / 3.0 }),
    }
}

fn <T> matched(t: T, n: i32) -> S<T> {
    return S<T> {
        a: match n { case 4 => 5 default => -8 },
        b: match n { case 4 => 200 default => 1 + 2 },
        c: match n { case 4 => 0.5 default => 1.0 / 3.0 },
        d: match n { case 4 => 0.1 default => 2 },
        e: match n { case 4 => ({ side(1); 300 }) default => ~0 },
        f: match n { case 4 => 70000 default => 1 },
        g: match n { case 4 => 0.1 default => 2 },
    }
}

fn <T> picked(t: T, n: i32) -> S<T> {
    return S<T> {
        a: if n > 3 => ({ side(1); 5 }) else => -8,
        b: if n > 3 => ({ side(1); 200 }) else => 3,
        c: if n > 3 => ({ side(1); 0.5 }) else => 0.2,
        d: if n > 3 => ({ side(1); 0.1 + 0.2 }) else => 1,
        e: if n > 3 => ({ side(1); 4 - 6 }) else => 1,
        f: if n > 3 => ({ side(1); 70000 }) else => 1,
        g: if n > 3 => ({ side(1); 0.1 }) else => 1,
    }
}

fn show(const p: S<bool>) {
    println(f"{p.a as i32} {p.b as i32} {p.c} {p.d} {p.e} {p.f} {p.g}")
}

fn main() -> i32 {
    show(divided(true))
    show(typed(true, 7, 200, 300, 1.5))
    show(blocks(true))
    show(matched(true, 4))
    show(matched(true, 3))
    show(picked(true, 4))
    show(picked(true, 3))
    return 0
}

// OUT:      2 128 0.5 3.5 -1 -14 0.5
// OUT-NEXT: 14 66 2.25 0.5 -300 1 2
// OUT-NEXT: 5 200 0.5 0.3 -2 70000 0.3333333333333333
// OUT-NEXT: 5 200 0.5 0.1 300 70000 0.1
// OUT-NEXT: -8 3 0.3333 2 -1 1 2
// OUT-NEXT: 5 200 0.5 0.3 -2 70000 0.1
// OUT-NEXT: -8 3 0.2 1 1 1 1

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
