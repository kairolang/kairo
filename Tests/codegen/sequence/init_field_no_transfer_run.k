// An initializer's fields run in the order written (structures.mdx,
// Aggregate Initialization), and a field may be left out when its type has
// a default constructor. A field whose type can be neither copied nor
// moved is built where it stands, in declaration order, so no local can
// hold it ahead of the initializer. A field written before it still runs
// first; a field written after it and declared after it runs in place
// after it. A nested initializer that leaves such a field out builds it
// in place too. The same holds for an initializer that takes its type
// from where it is used and for a variant's payload. A field with no
// effect and no state read is never out of order, wherever it is written.

import std::io::println

var live: i32 = 0

class Pin {
    pub var v: i32 = 0
    fn Pin(self) { }
    fn Pin(self, v: i32) { self.v = v }
    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete
}

class Res {
    pub var id: i32 = 0
    fn Res(self) { }
    fn Res(self, id: i32) { self.id = id; live += 1 }
    @move fn Res(self, other: Self) { self.id = other.id; other.id = 0 }
    fn op finally(self) {
        if self.id > 0 { live -= 1 }
        self.id = 0
    }
}

struct PinS { var v: i32; var p: Pin }
struct Outer { var n: i32; var pin: PinS; var a: Res }
struct Flat { var v: i32; var w: i32; var p: Pin; var u: i32 }
enum E { A { p: Pin, m: i32, q: i32 }, B }
enum F { A { n: i32, p: Pin }, B }

fn say(x: i32) -> i32 {
    println(f"say {x}")
    return x
}

fn nested() -> i32 {
    var o = Outer { pin: PinS { v: 3 }, a: Res(8), n: 1 }
    return o.pin.v * 100 + o.pin.p.v * 10 + o.a.id
}

fn nested_effects() -> i32 {
    var o = Outer { pin: PinS { v: say(5) }, n: 6, a: Res(say(7)) }
    return o.n * 100 + o.pin.v * 10 + o.a.id
}

fn main() -> i32 {
    println(f"nested {nested()} live {live}")
    println(f"nested effects {nested_effects()} live {live}")

    var f = Flat { w: say(1), p: Pin(say(2)), u: say(3), v: 4 }
    println(f"flat {f.v} {f.w} {f.p.v} {f.u}")

    var g: Flat = { .u: say(11), .w: say(12), .v: 13 }
    println(f"anon {g.v} {g.w} {g.p.v} {g.u}")

    var e = E::A { q: say(8), p: Pin(say(9)), m: say(10) }
    println("variant built")

    // a literal has no order to keep: written after the pinned field and
    // declared before it, it is still built in place
    var h = F::A { p: Pin(say(14)), n: 15 }
    println("variant literal built")
    return 0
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
// OUT:      nested 308 live 0
// OUT-NEXT: say 5
// OUT-NEXT: say 7
// OUT-NEXT: nested effects 657 live 0
// OUT-NEXT: say 1
// OUT-NEXT: say 2
// OUT-NEXT: say 3
// OUT-NEXT: flat 4 1 2 3
// OUT-NEXT: say 11
// OUT-NEXT: say 12
// OUT-NEXT: anon 13 12 0 11
// OUT-NEXT: say 8
// OUT-NEXT: say 9
// OUT-NEXT: say 10
// OUT-NEXT: variant built
// OUT-NEXT: say 14
// OUT-NEXT: variant literal built
