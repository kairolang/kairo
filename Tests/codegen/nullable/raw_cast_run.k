// Inside `unsafe`, a cast to a nullable raw pointer converts the pointer
// exactly as the cast to the raw pointer does, then wraps it; a null source
// stays null. `second` is a base that does not sit at offset 0, so its
// casts move the address.

import std::io::println

class First { pub var a: i32 = 1 fn First(self) { } }
class Second { pub var b: i32 = 2 fn Second(self) { } }
class Both derives First, Second {
    pub var c: i32 = 3
    fn Both(self) { First::First(self) Second::Second(self) }
}

// A nullable source (the cast is lifted over null).
fn bytes(cp: (unsafe *const u8)?, plain: unsafe *u8) {
    var unsafe *p? = unsafe (cp as (unsafe *u8)?)
    if p? { println(f"const: {p == plain} {unsafe *p}") } else { println("const: null") }
}

fn ints(vp: (unsafe *void)?, plain: unsafe *i32) {
    var unsafe *p? = unsafe (vp as (unsafe *i32)?)
    if p? { println(f"void: {p == plain} {unsafe *p}") } else { println("void: null") }
}

fn down(sp: (unsafe *Second)?, plain: unsafe *Both) {
    var unsafe *p? = unsafe (sp as (unsafe *Both)?)
    if p? { println(f"down: {p == plain} {unsafe p->c}") } else { println("down: null") }
}

// A source that is not nullable.
fn direct(k: unsafe *const u8, v: unsafe *void, s: unsafe *Second) {
    var unsafe *a? = unsafe (k as (unsafe *u8)?)
    var unsafe *b? = unsafe (v as (unsafe *i32)?)
    var unsafe *c? = unsafe (s as (unsafe *Both)?)
    if a? { println(f"direct const: {a == unsafe (k as unsafe *u8)} {unsafe *a}") }
    if b? { println(f"direct void: {b == unsafe (v as unsafe *i32)} {unsafe *b}") }
    if c? { println(f"direct down: {c == unsafe (s as unsafe *Both)} {unsafe c->c}") }
}

fn main() -> i32 {
    var n: u8 = 7
    var i: i32 = 9
    var x = Both()

    var k: unsafe *const u8 = unsafe &n
    var v: unsafe *void = unsafe (&i as unsafe *void)
    var w: unsafe *Both = unsafe &x
    var s: unsafe *Second = unsafe (w as unsafe *Second)

    bytes(k, unsafe (k as unsafe *u8))
    bytes(null, unsafe (k as unsafe *u8))
    ints(v, unsafe (v as unsafe *i32))
    ints(null, unsafe (v as unsafe *i32))
    down(s, w)
    down(null, w)
    direct(k, v, s)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      const: true 7
// CHECK-NEXT: const: null
// CHECK-NEXT: void: true 9
// CHECK-NEXT: void: null
// CHECK-NEXT: down: true 3
// CHECK-NEXT: down: null
// CHECK-NEXT: direct const: true 7
// CHECK-NEXT: direct void: true 9
// CHECK-NEXT: direct down: true 3
