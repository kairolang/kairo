// The records whose fields stay in declared order, each with the layout
// its declaration spells: a union, an `@packed` record, a record with
// `@align` on it or on a field, a record imported from C or declared
// with C linkage, a generic record, a class with a base or a virtual method, a tuple, and a record
// with a field the order is not decided over: an enum with payloads, a
// `T?` that is no pointer. A field of a type with a constructor or a
// destructor keeps its place (built in declared order, destroyed in
// reverse) and the plain fields between two of them move: Held is 32.

ffi "c" import "pinned_c.h"

import std::io::println

union U { var a: u8; var b: u64 }

@packed struct P { var a: u8; var b: u64; var c: u8 }
@align(16) struct A16 { var a: u8; var b: u64; var c: u8 }
struct FA { var a: u8; @align(8) var b: u8; var c: u64; var d: u8 }

ffi "c" struct CDecl { var a: u8; var b: u64; var c: u8 }

struct <T> G { var a: u8; var b: T; var c: u8 }

class Base { pub var x: u64 }
class Der derives Base { pub var a: u8; pub var b: u64; pub var c: u8 }

class Virt {
    pub var a: u8
    pub var b: u64
    pub var c: u8
    virtual fn f(self) -> i32 { return 1 }
}

var log: i32 = 0

class Noisy {
    pub var id: i32
    fn Noisy(self, id: i32) { self.id = id }
    @move fn Noisy(self, other: Self) = default
    fn op finally(self) { log = log * 10 + self.id }
}

struct Held {
    var a:      u8
    var b:      u64
    var first:  Noisy = Noisy(1)
    var c:      u8
    var d:      u64
    var second: Noisy = Noisy(2)
}

enum Shape {
    Wide { v: u64 },
    Narrow { w: u32 },
    Empty,
}

struct WithAdt { var a: u8; var s: Shape = .Empty; var b: u64; var c: u8 }
struct WithOpt { var a: u8; var n: i32?; var b: u64; var c: u8 }

fn build_and_drop() {
    var h = Held { a: 1, b: 2, c: 3, d: 4 }
    if ((&h.first as usize) - (&h.a as usize)) != 4 { log = -1 }
    if ((&h.second as usize) - (&h.a as usize)) != 20 { log = -1 }
    if h.a != 1 { log = -1 }
}

fn main() -> i32 {
    if sizeof U != 8 { return 1 }
    if (sizeof P != 10) || (alignof P != 1) { return 2 }
    if (sizeof A16 != 32) || (alignof A16 != 16) { return 3 }
    if sizeof FA != 32 { return 4 }
    if sizeof G<u64> != 24 { return 5 }
    if sizeof Der != 32 { return 6 }
    if sizeof Virt != 32 { return 7 }
    if sizeof CRec != 24 { return 8 }
    if sizeof CDecl != 24 { return 13 }
    var tup: (u8, u64, u8) = (1, 2, 3)
    if ((&tup.1 as usize) - (&tup.0 as usize)) != 8 { return 9 }
    if sizeof Held != 32 { return 10 }
    if sizeof WithAdt != 40 { return 11 }
    if sizeof WithOpt != 32 { return 12 }

    // Declared order is storage order in each of them.
    var p = P { a: 1, b: 2, c: 3 }
    if ((unsafe &p.b as usize) - (&p.a as usize)) != 1 { return 20 }
    if ((&p.c as usize) - (&p.a as usize)) != 9 { return 21 }
    var a = A16 { a: 1, b: 2, c: 3 }
    if ((&a.b as usize) - (&a.a as usize)) != 8 { return 22 }
    if ((&a.c as usize) - (&a.a as usize)) != 16 { return 23 }
    var f = FA { a: 1, b: 2, c: 3, d: 4 }
    if ((&f.b as usize) - (&f.a as usize)) != 8 { return 24 }
    if ((&f.d as usize) - (&f.a as usize)) != 24 { return 25 }
    var g = G<u64> { a: 1, b: 2, c: 3 }
    if ((&g.b as usize) - (&g.a as usize)) != 8 { return 26 }
    if ((&g.c as usize) - (&g.a as usize)) != 16 { return 27 }
    var c = CRec { a: 1, b: 2, c: 3 }
    if ((&c.b as usize) - (&c.a as usize)) != 8 { return 28 }
    if ((&c.c as usize) - (&c.a as usize)) != 16 { return 29 }
    var cd = CDecl { a: 1, b: 2, c: 3 }
    if ((&cd.b as usize) - (&cd.a as usize)) != 8 { return 34 }
    if ((&cd.c as usize) - (&cd.a as usize)) != 16 { return 35 }
    var w = WithAdt { a: 1, b: 2, c: 3 }
    if ((&w.b as usize) - (&w.a as usize)) != 24 { return 30 }
    if ((&w.c as usize) - (&w.a as usize)) != 32 { return 31 }
    var o = WithOpt { a: 1, n: 5, b: 2, c: 3 }
    if ((&o.b as usize) - (&o.a as usize)) != 16 { return 32 }
    if ((&o.c as usize) - (&o.a as usize)) != 24 { return 33 }

    // Built in declared order, destroyed in reverse: second, then first.
    build_and_drop()
    println(f"dropped {log}")
    if log != 21 { return 40 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines < %t.out
// OUT: dropped 21
