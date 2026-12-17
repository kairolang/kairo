// A literal that nothing else decides in a generic construction or call
// takes the type that construction or call is expected to have: `var b:
// Box<i64> = Box(6)` is a Box<i64>, as `var x: i64 = 6` is an i64. Every
// place a value of a type is expected is written with its list and inferred,
// and a literal nothing expects stays an i32.

import std::io::*

class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) { self.v = v }
}

struct <T> Bx {
    pub var v: T
}

fn <T> mk(x: T) -> Box<T> { return Box<T>(x) }
fn <T> id(x: T) -> T { return x }
fn <T> width(b: Box<T>) -> usize = sizeof T
fn <T> bits(x: T) -> usize = sizeof T

class Holder {
    pub var b: Box<i64> = Box(5)
    pub var c: Box<u8>  = Box(6)
}

class HolderW {
    pub var b: Box<i64> = Box<i64>(5)
    pub var c: Box<u8>  = Box<u8>(6)
}

struct Pt {
    pub var b: Box<i64> = Box<i64>(0)
    pub var c: Box<u8>  = Box<u8>(0)
}

fn ret_w() -> Box<i64> { return Box<i64>(10) }
fn ret_a() -> Box<i64> { return Box(11) }
fn ret_b() -> Box<i64> { return mk(12) }
fn dflt(b: Box<i64> = Box(13)) -> i64 { return b.v }
fn dflt_w(b: Box<i64> = Box<i64>(14)) -> i64 { return b.v }
fn take(b: Box<i64>) -> usize { return width(b) }
fn takef(b: Box<f32>) -> usize { return width(b) }

fn main() -> i32 {
    // declared variable
    var a1: Box<i64> = Box<i64>(6)
    println(f"{width(a1)} {a1.v}")
    var a2: Box<i64> = Box(6)
    println(f"{width(a2)} {a2.v}")
    var a3: Box<i64> = mk<i64>(6)
    println(f"{width(a3)} {a3.v}")
    var a4: Box<i64> = mk(6)
    println(f"{width(a4)} {a4.v}")

    // assignment
    var s: Box<i64> = Box<i64>(0)
    s = Box<i64>(7)
    println(f"{width(s)} {s.v}")
    s = Box(8)
    println(f"{width(s)} {s.v}")
    s = mk(9)
    println(f"{width(s)} {s.v}")

    // return
    var r1 = ret_w()
    println(f"{width(r1)} {r1.v}")
    var r2 = ret_a()
    println(f"{width(r2)} {r2.v}")
    var r3 = ret_b()
    println(f"{width(r3)} {r3.v}")

    // argument of a call with one parameter type
    println(f"{take(Box<i64>(1))} {take(Box(2))} {take(mk(3))}")
    println(f"{takef(Box<f32>(2.5))} {takef(Box(2.5))} {takef(Box(2))}")

    // argument of a method on a receiver of known type
    var bs: [Box<i64>]
    bs.push(Box<i64>(1))
    bs.push(Box(2))
    bs.push(mk(3))
    println(f"{bs.size()} {width(bs[1])} {bs[0].v} {bs[1].v} {bs[2].v}")

    // default argument
    println(f"{dflt()} {dflt_w()}")

    // field initializer
    var h = Holder()
    println(f"{width(h.b)} {h.b.v} {width(h.c)} {h.c.v}")
    var hw = HolderW()
    println(f"{width(hw.b)} {hw.b.v} {width(hw.c)} {hw.c.v}")

    // struct literal field
    var pw = Pt { b: Box<i64>(1), c: Box<u8>(2) }
    println(f"{width(pw.b)} {pw.b.v} {width(pw.c)} {pw.c.v}")
    var pi = Pt { b: Box(1), c: Box(2) }
    println(f"{width(pi.b)} {pi.b.v} {width(pi.c)} {pi.c.v}")

    // array and tuple elements
    var arr: [Box<i64>] = [Box<i64>(4), Box(5), mk(6)]
    println(f"{width(arr[0])} {arr[0].v} {arr[1].v} {arr[2].v}")
    var tp: (Box<i64>, Box<u8>) = (Box(1), Box(2))
    println(f"{width(tp.0)} {tp.0.v} {width(tp.1)} {tp.1.v}")

    // nullable place
    var o: Box<i64>? = Box(3)
    println(f"{width(unwrap!(o))}")

    // nested constructions and calls
    var n1: Box<Box<i64>> = Box<Box<i64>>(Box<i64>(6))
    println(f"{width(n1.v)} {n1.v.v}")
    var n2: Box<Box<i64>> = Box(Box(7))
    println(f"{width(n2.v)} {n2.v.v}")
    var n3: Box<Box<i64>> = Box(mk(8))
    println(f"{width(n3.v)} {n3.v.v}")
    var n4: Box<Box<i64>> = mk(mk(9))
    println(f"{width(n4.v)} {n4.v.v}")
    var n5: Box<Box<i64>> = mk(Box(10))
    println(f"{width(n5.v)} {n5.v.v}")

    // braces
    var q1: Bx<i64> = Bx<i64> { v: 4 }
    println(f"{bits(q1.v)} {q1.v}")
    var q2: Bx<i64> = Bx { v: 5 }
    println(f"{bits(q2.v)} {q2.v}")

    // another integer width, and a float
    var u1: Box<u8> = Box(200)
    println(f"{width(u1)} {u1.v}")
    var f1: Box<f32> = Box(2.5)
    var f2: Box<f64> = Box(3)
    println(f"{width(f1)} {width(f2)}")

    // a literal nothing expects stays an i32 (an f64 for a float)
    var c1 = Box(6)
    var c2 = Box(2.5)
    var c3 = mk(6)
    println(f"{width(c1)} {width(c2)} {width(c3)} {width(Box(6))}")

    // a generic function's own result
    var i1: i64 = id(3)
    var i2: u8 = id(250)
    var i3: u8 = id<u8>(251)
    println(f"{i1} {i2} {i3}")
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: {{^}}8 6{{$}}
// CHECK-NEXT: {{^}}8 6{{$}}
// CHECK-NEXT: {{^}}8 6{{$}}
// CHECK-NEXT: {{^}}8 6{{$}}
// CHECK-NEXT: {{^}}8 7{{$}}
// CHECK-NEXT: {{^}}8 8{{$}}
// CHECK-NEXT: {{^}}8 9{{$}}
// CHECK-NEXT: {{^}}8 10{{$}}
// CHECK-NEXT: {{^}}8 11{{$}}
// CHECK-NEXT: {{^}}8 12{{$}}
// CHECK-NEXT: {{^}}8 8 8{{$}}
// CHECK-NEXT: {{^}}4 4 4{{$}}
// CHECK-NEXT: {{^}}3 8 1 2 3{{$}}
// CHECK-NEXT: {{^}}13 14{{$}}
// CHECK-NEXT: {{^}}8 5 1 6{{$}}
// CHECK-NEXT: {{^}}8 5 1 6{{$}}
// CHECK-NEXT: {{^}}8 1 1 2{{$}}
// CHECK-NEXT: {{^}}8 1 1 2{{$}}
// CHECK-NEXT: {{^}}8 4 5 6{{$}}
// CHECK-NEXT: {{^}}8 1 1 2{{$}}
// CHECK-NEXT: {{^}}8{{$}}
// CHECK-NEXT: {{^}}8 6{{$}}
// CHECK-NEXT: {{^}}8 7{{$}}
// CHECK-NEXT: {{^}}8 8{{$}}
// CHECK-NEXT: {{^}}8 9{{$}}
// CHECK-NEXT: {{^}}8 10{{$}}
// CHECK-NEXT: {{^}}8 4{{$}}
// CHECK-NEXT: {{^}}8 5{{$}}
// CHECK-NEXT: {{^}}1 200{{$}}
// CHECK-NEXT: {{^}}4 8{{$}}
// CHECK-NEXT: {{^}}4 8 4 4{{$}}
// CHECK-NEXT: {{^}}3 250 251{{$}}
