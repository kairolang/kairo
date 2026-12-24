// A const field with no initializer beside a field that stays unset: braces
// give the const field its value, or leave it out for its type's default, and
// the other field is set after them.

ffi "c++" import "const_field_left_out_of_braces.h"

import std::io::println

struct Number { const n: i32; var x: i32 }

struct Plain {
    const n: i32
    var   b: bool
}

class Hidden {
    pub const n: i32
    pub var   b: bool
}

struct Pointed {
    const p: *i32
    var   q: *i32
}

struct Left {
    const f: Number
    const c: CxxNumber
    const r: [Number; 2]
    var   b: bool
    var   x: i32
}

struct Built {
    const f: Number
    const c: CxxNumber
    var   x: i32

    fn Built(self) {
        self.f = Number { n: 1, x: 2 }
        self.c = CxxNumber { n: 3, x: 4 }
        self.x = 5
    }
}

fn main() {
    var a = Plain { n: 2 }
    a.b = true
    var h = Hidden { n: 3, b: true }
    println(f"{a.n} {a.b} {h.n} {h.b}")
    // CHECK: {{^}}2 true 3 true{{$}}
    var k: i32 = 4
    var p      = Pointed { p: &k }
    p.q = &k
    println(f"{*p.p + *p.q}")
    // CHECK-NEXT: {{^}}8{{$}}
    var l = Left { x: 1 }
    l.b = true
    println(f"{l.f.n} {l.f.x} {l.c.n} {l.c.x} {l.r[1].n} {l.b} {l.x}")
    // CHECK-NEXT: {{^}}0 0 0 0 0 true 1{{$}}
    var g = Left { f: Number { n: 6, x: 7 }, x: 1 }
    g.b = false
    println(f"{g.f.n} {g.f.x} {g.c.n} {g.b}")
    // CHECK-NEXT: {{^}}6 7 0 false{{$}}
    var u = Built { x: 8 }
    println(f"{u.f.n} {u.c.x} {u.x}")
    // CHECK-NEXT: {{^}}0 0 8{{$}}
    println(f"{Built().f.n} {Built().c.x}")
    // CHECK-NEXT: {{^}}1 4{{$}}
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
