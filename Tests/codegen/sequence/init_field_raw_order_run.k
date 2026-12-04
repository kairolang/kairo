// An initializer's fields run in the order written (structures.mdx,
// Aggregate Initialization). A field whose type can be neither copied nor
// moved is built where it is kept, so when a field written after it is
// declared before it, no value built in declaration order keeps the
// written order. The initializer of a local is then built field by field
// in the local's own storage, each field in place, as written: every
// `say` and every constructor below prints in the order the source reads.
// A field the initializer leaves out is built from its default after the
// written ones, in declaration order. `live` counts the values that still
// own something, so a field destroyed twice or never shows at the end.

import std::io::println

var live: i32 = 0

class Pin {
    pub var v: i32 = 0
    fn Pin(self) { println("Pin()") }
    fn Pin(self, v: i32) { self.v = v; println(f"Pin {v}") }
    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete
}

// Counts itself, so the end of each scope is checked.
class Cnt {
    pub var id: i32 = 0
    fn Cnt(self) { }
    fn Cnt(self, id: i32) { self.id = id; live += 1; println(f"Cnt {id}") }
    @copy fn Cnt(self, const other: Self) = delete
    @move fn Cnt(self, other: Self) = delete
    fn op finally(self) {
        if self.id > 0 { live -= 1; println(f"~Cnt {self.id}") }
        self.id = 0
    }
}

fn say(x: i32) -> i32 {
    println(f"say {x}")
    return x
}

struct PinS { var v: i32; var p: Pin }
struct Mid { var a: i32; var p: Pin; var b: i32 }
struct Two { var p: Cnt; var q: Cnt }
struct Outer { var n: i32; var pin: PinS; var c: Cnt }
struct Deep { var n: i32; var o: Outer }
struct Arr { var n: i32; var two: [PinS; 2] }
struct <T> G { var v: i32; var t: T }

struct Def {
    var a: i32 = 7
    var b: i32 = say(40)
    var p: Pin
    var c: i32 = b + 1
    var q: Pin = Pin(say(50))
    var arr: [i32; 2] = [say(60), 61]
    var z: bool = true
    var w: i32
}

// The field that cannot be moved, written first.
fn first() -> i32 {
    var s = PinS { p: Pin(say(1)), v: say(2) }
    return s.v * 10 + s.p.v
}

// Written in the middle: the field after it is declared before it.
fn middle() -> i32 {
    var m = Mid { b: say(3), p: Pin(say(4)), a: say(5) }
    return m.a * 100 + m.p.v * 10 + m.b
}

// Written last: every field with an effect is before it, so the fields
// are bound in the order written and the value is built in place.
fn last() -> i32 {
    var m = Mid { b: say(6), a: say(7), p: Pin(say(8)) }
    return m.a * 100 + m.p.v * 10 + m.b
}

// Two such fields, written against their declaration order.
fn two() -> i32 {
    var t = Two { q: Cnt(say(9)), p: Cnt(say(10)) }
    return t.p.id * 100 + t.q.id
}

// The inner initializer is the one written out of order: the outer one is
// built around it, field by field too.
fn nested_inner() -> i32 {
    var o = Outer { n: say(11), pin: PinS { p: Pin(say(12)), v: say(13) }, c: Cnt(say(14)) }
    return o.n * 1000 + o.pin.v * 100 + o.pin.p.v * 10 + o.c.id
}

// The outer one is: `n` is declared before `pin` and written after it.
fn nested_outer() -> i32 {
    var o = Outer { pin: PinS { v: 3 }, c: Cnt(say(15)), n: say(16) }
    return o.n * 1000 + o.pin.v * 100 + o.c.id
}

// Both, two initializers deep.
fn nested_deep() -> i32 {
    var d = Deep { o: Outer { c: Cnt(say(17)), pin: PinS { p: Pin(say(18)), v: say(19) }, n: say(20) }, n: say(21) }
    return d.n * 1000 + d.o.n * 100 + d.o.pin.v + d.o.c.id
}

// An element of an array field.
fn array_field() -> i32 {
    var a = Arr { two: [PinS { p: Pin(say(22)), v: say(23) }, PinS { v: say(24), p: Pin(say(25)) }], n: say(26) }
    return a.n * 1000 + a.two[0].v * 100 + a.two[1].v + a.two[1].p.v
}

// Fields left out: each default runs after the written fields, in
// declaration order, and reads the fields declared before it.
fn defaults() -> i32 {
    var d = Def { w: say(27), p: Pin(say(28)), a: say(29) }
    var z = 0
    if d.z { z = 1 }
    return d.a + d.b + d.c + d.q.v + d.arr[0] + d.arr[1] + d.w + z
}

// A const local: its defaults are built the same way.
fn const_defaults() -> i32 {
    const d = Def { w: say(64), p: Pin(say(65)), a: say(66) }
    return d.a + d.b + d.c + d.w
}

// An instance of a generic struct: its own field decides.
fn instance() -> i32 {
    var g = G<Pin> { t: Pin(say(30)), v: say(31) }
    return g.v * 100 + g.t.v
}

// The initializer that takes its type from the local.
fn anon() -> i32 {
    var s: PinS = { .p: Pin(say(32)), .v: say(33) }
    return s.v * 100 + s.p.v
}

// A const local, and one in a nested block and a loop.
fn scopes() -> i32 {
    const s  = PinS { p: Pin(say(34)), v: say(35) }
    var  sum = s.v
    for var i = 0; i < 2; i += 1 {
        var t = Two { q: Cnt(say(36 + i)), p: Cnt(say(46 + i)) }
        sum += t.q.id
    }

    return sum
}

// The local is ended early on one path only: its storage carries a flag.
fn ended(early: bool) -> i32 {
    var t = Two { q: Cnt(say(60)), p: Cnt(say(61)) }
    if early {
        t.finally()
        println("ended early")
        return 1
    }

    return t.q.id
}

// Ended on every path.
fn ended_always() -> i32 {
    var t = Two { q: Cnt(say(62)), p: Cnt(say(63)) }
    var n = t.p.id
    t.finally()
    println("ended")
    return n
}

// A local of a closure's body.
fn closure() -> i32 {
    var f = fn () -> i32 {
        var s = PinS { p: Pin(say(70)), v: say(71) }
        return s.v * 100 + s.p.v
    }

    return f()
}

fn main() -> i32 {
    println(f"first {first()} live {live}")
    println(f"middle {middle()} live {live}")
    println(f"last {last()} live {live}")
    println(f"two {two()} live {live}")
    println(f"nested inner {nested_inner()} live {live}")
    println(f"nested outer {nested_outer()} live {live}")
    println(f"nested deep {nested_deep()} live {live}")
    println(f"array field {array_field()} live {live}")
    println(f"defaults {defaults()} live {live}")
    println(f"const defaults {const_defaults()} live {live}")
    println(f"instance {instance()} live {live}")
    println(f"anon {anon()} live {live}")
    println(f"scopes {scopes()} live {live}")
    println(f"ended {ended(true)} live {live}")
    println(f"ended {ended(false)} live {live}")
    println(f"ended always {ended_always()} live {live}")
    println(f"closure {closure()} live {live}")
    return live
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.o2.d
// RUN: rm -f %t.exe %t.o2.exe %t.out %t.o2.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.o2.d
// RUN: %t.o2.exe > %t.o2.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.o2.out
// OUT:      say 1
// OUT-NEXT: Pin 1
// OUT-NEXT: say 2
// OUT-NEXT: first 21 live 0
// OUT-NEXT: say 3
// OUT-NEXT: say 4
// OUT-NEXT: Pin 4
// OUT-NEXT: say 5
// OUT-NEXT: middle 543 live 0
// OUT-NEXT: say 6
// OUT-NEXT: say 7
// OUT-NEXT: say 8
// OUT-NEXT: Pin 8
// OUT-NEXT: last 786 live 0
// OUT-NEXT: say 9
// OUT-NEXT: Cnt 9
// OUT-NEXT: say 10
// OUT-NEXT: Cnt 10
// The scope's end destroys the fields in reverse declaration order.
// OUT-NEXT: ~Cnt 9
// OUT-NEXT: ~Cnt 10
// OUT-NEXT: two 1009 live 0
// OUT-NEXT: say 11
// OUT-NEXT: say 12
// OUT-NEXT: Pin 12
// OUT-NEXT: say 13
// OUT-NEXT: say 14
// OUT-NEXT: Cnt 14
// OUT-NEXT: ~Cnt 14
// OUT-NEXT: nested inner 12434 live 0
// OUT-NEXT: Pin()
// OUT-NEXT: say 15
// OUT-NEXT: Cnt 15
// OUT-NEXT: say 16
// OUT-NEXT: ~Cnt 15
// OUT-NEXT: nested outer 16315 live 0
// OUT-NEXT: say 17
// OUT-NEXT: Cnt 17
// OUT-NEXT: say 18
// OUT-NEXT: Pin 18
// OUT-NEXT: say 19
// OUT-NEXT: say 20
// OUT-NEXT: say 21
// OUT-NEXT: ~Cnt 17
// OUT-NEXT: nested deep 23036 live 0
// OUT-NEXT: say 22
// OUT-NEXT: Pin 22
// OUT-NEXT: say 23
// OUT-NEXT: say 24
// OUT-NEXT: say 25
// OUT-NEXT: Pin 25
// OUT-NEXT: say 26
// OUT-NEXT: array field 28349 live 0
// OUT-NEXT: say 27
// OUT-NEXT: say 28
// OUT-NEXT: Pin 28
// OUT-NEXT: say 29
// OUT-NEXT: say 40
// OUT-NEXT: say 50
// OUT-NEXT: Pin 50
// OUT-NEXT: say 60
// OUT-NEXT: defaults 309 live 0
// OUT-NEXT: say 64
// OUT-NEXT: say 65
// OUT-NEXT: Pin 65
// OUT-NEXT: say 66
// OUT-NEXT: say 40
// OUT-NEXT: say 50
// OUT-NEXT: Pin 50
// OUT-NEXT: say 60
// OUT-NEXT: const defaults 211 live 0
// OUT-NEXT: say 30
// OUT-NEXT: Pin 30
// OUT-NEXT: say 31
// OUT-NEXT: instance 3130 live 0
// OUT-NEXT: say 32
// OUT-NEXT: Pin 32
// OUT-NEXT: say 33
// OUT-NEXT: anon 3332 live 0
// OUT-NEXT: say 34
// OUT-NEXT: Pin 34
// OUT-NEXT: say 35
// OUT-NEXT: say 36
// OUT-NEXT: Cnt 36
// OUT-NEXT: say 46
// OUT-NEXT: Cnt 46
// OUT-NEXT: ~Cnt 36
// OUT-NEXT: ~Cnt 46
// OUT-NEXT: say 37
// OUT-NEXT: Cnt 37
// OUT-NEXT: say 47
// OUT-NEXT: Cnt 47
// OUT-NEXT: ~Cnt 37
// OUT-NEXT: ~Cnt 47
// OUT-NEXT: scopes 108 live 0
// OUT-NEXT: say 60
// OUT-NEXT: Cnt 60
// OUT-NEXT: say 61
// OUT-NEXT: Cnt 61
// OUT-NEXT: ~Cnt 60
// OUT-NEXT: ~Cnt 61
// OUT-NEXT: ended early
// OUT-NEXT: ended 1 live 0
// OUT-NEXT: say 60
// OUT-NEXT: Cnt 60
// OUT-NEXT: say 61
// OUT-NEXT: Cnt 61
// OUT-NEXT: ~Cnt 60
// OUT-NEXT: ~Cnt 61
// OUT-NEXT: ended 60 live 0
// OUT-NEXT: say 62
// OUT-NEXT: Cnt 62
// OUT-NEXT: say 63
// OUT-NEXT: Cnt 63
// OUT-NEXT: ~Cnt 62
// OUT-NEXT: ~Cnt 63
// OUT-NEXT: ended
// OUT-NEXT: ended always 63 live 0
// OUT-NEXT: say 70
// OUT-NEXT: Pin 70
// OUT-NEXT: say 71
// OUT-NEXT: closure 7170 live 0
