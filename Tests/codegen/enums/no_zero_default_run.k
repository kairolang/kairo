// A closed enum with no variant of value 0 is never zero-filled: each value
// the program reads is one that was assigned, so a match over every variant
// always takes an arm. A local assigned later, a field set after its record
// is built, an array built whole, a runtime-sized array filled by index, a
// constructor that sets the field, a generic instance and a vector hold only
// such values. An enum with a variant of value 0 keeps its default, at the
// front or not, and so does an `@open` one.

import std::io::println

enum Col { R = 1, G = 5, B = 7, W = 9 }
enum Neg derives i8 { Low = -1, High = 1 }
enum Mid derives i8 { M = -1, Z = 0, P = 1 }
enum Zero { N, A, B }
@open enum Open { A = 1, B = 2 }

struct Rec { var n: i32  var c: Col }
struct Outer { var r: Rec  var k: i32 = 4 }
class <T> Box { pub var v: T  pub var n: i32 = 3 }
class Made {
    pub var c: Col
    fn Made(self, b: bool) { if b { self.c = .B } else { self.c = .W } }
}

struct Holds { var z: Zero  var m: Mid  var o: Open  var a: [Mid; 2] }

var g_mid: Mid
var g_col: Col = .W

fn name(c: Col) -> i32 {
    match c {
        case .R { return 1 }
        case .G { return 2 }
        case .B { return 3 }
        case .W { return 4 }
    }
}

fn late(b: bool) -> Col {
    var c: Col
    if b { c = .G } else { c = .W }
    return c
}

fn sign(n: i32) -> i32 {
    var s: Neg
    if n < 0 { s = .Low } else { s = .High }
    return s as i8
}

fn main() -> i32 {
    println(f"local {name(late(true))} {name(late(false))} {sign(-4)} {sign(4)}")

    var r: Rec
    r.c = .B
    var o = Outer{}
    o.r.c = .R
    println(f"field {name(r.c)} {r.n} {name(o.r.c)} {o.k}")

    var b = Box<Col>{}
    b.v = .G
    var b2 = Box<Col>{ v: .W }
    println(f"instance {name(b.v)} {b.n} {name(b2.v)}")
    println(f"ctor {name(Made(true).c)} {name(Made(false).c)} {name(g_col)}")

    var a: [Col; 3] = [Col::R, Col::G, Col::W]
    var t: (Col, i32) = (Col::B, 8)
    var v: [Col]
    v.push(.W)
    v.push(.R)
    println(f"parts {name(a[0])} {name(a[2])} {name(t.0)} {t.1} {name(v[0])} {name(v[1])}")

    var none: Col?
    var some: Col? = .G
    println(f"nullable {none == null} {name(some ?? Col::R)}")

    var z: Zero
    var h: Holds
    var zs: [Zero; 2]
    var bz = Box<Mid>()
    println(f"default {z == Zero::N} {h.z == Zero::N} {h.m == Mid::Z} {h.o as u32} {h.a[1] == Mid::Z}")
    println(f"default {zs[1] == Zero::N} {bz.v == Mid::Z} {g_mid == Mid::Z} {Zero() == Zero::N} {Mid{} == Mid::Z}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      local 2 4 -1 1
// CHECK-NEXT: field 3 0 1 4
// CHECK-NEXT: instance 2 3 4
// CHECK-NEXT: ctor 3 4 4
// CHECK-NEXT: parts 1 4 3 8 4 1
// CHECK-NEXT: nullable true 2
// CHECK-NEXT: default true true true 0 true
// CHECK-NEXT: default true true true true true
