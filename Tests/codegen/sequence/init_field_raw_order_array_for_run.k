// An array local and a C-style `for` variable built in the order written.
// Each element of an array local whose literal holds initializers with a
// field that can be neither copied nor moved, written against declaration
// order, is built in place in the local's storage, field by field, as
// written. A `for` variable's initializer is built the same way, and the
// variable lives until the loop ends. A field value that leaves mid-build
// destroys exactly the elements and fields built by then, the last built
// first. `made` and `gone` count constructions and destructions, `live`
// the values that still own something.

import std::io::println

var live: i32 = 0
var made: i32 = 0
var gone: i32 = 0

class Cnt {
    pub var id: i32 = 0
    fn Cnt(self) { }
    fn Cnt(self, id: i32) { self.id = id; live += 1; made += 1; println(f"Cnt {id}") }
    @copy fn Cnt(self, const other: Self) = delete
    @move fn Cnt(self, other: Self) = delete
    fn op finally(self) {
        if self.id > 0 { live -= 1; gone += 1; println(f"~Cnt {self.id}") }
        self.id = 0
    }
}

struct Oops { var code: i32 }

fn may(at: i32, here: i32) panic(Oops) -> i32 {
    println(f"may {here}")
    if at == here { panic Oops { code: here } }
    return here
}

// Declared v, p; written p, v.
struct PinS { var v: i32; var p: Cnt }

fn array(at: i32) panic(Oops) -> i32 {
    var a: [PinS; 2] = [PinS { p: Cnt(may(at, 1)), v: may(at, 2) }, PinS { p: Cnt(may(at, 3)), v: may(at, 4) }]
    println("built")
    return a[0].v + a[1].v + a[0].p.id + a[1].p.id
}

fn looped(at: i32) panic(Oops) -> i32 {
    var n = 0
    for var s = PinS { p: Cnt(may(at, 1)), v: may(at, 2) }; s.v < 6; s.v += 2 {
        println(f"step {s.v}")
        n += 1
    }

    println("after")
    return n
}

var fails: i32 = 0

fn report(const name: string, r: i32) {
    println(f"{name}: {r} made {made} gone {gone} live {live}")
    if live != 0 || made != gone {
        fails += 1
    }

    made = 0
    gone = 0
    live = 0
}

fn main() -> i32 {
    for var at = 0; at <= 4; at += 1 {
        var r = 0
        try { r = array(at) } catch e: Oops { r = -e.code }
        report(f"array {at}", r)
    }

    for var at = 0; at <= 2; at += 1 {
        var r = 0
        try { r = looped(at) } catch e: Oops { r = -e.code }
        report(f"looped {at}", r)
    }

    println(f"fails {fails}")
    return fails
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
//
// Built as written; the scope's end destroys the last element first.
// OUT:      may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: may 3
// OUT-NEXT: Cnt 3
// OUT-NEXT: may 4
// OUT-NEXT: built
// OUT-NEXT: ~Cnt 3
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: array 0: 10 made 2 gone 2 live 0
// OUT-NEXT: may 1
// OUT-NEXT: array 1: -1 made 0 gone 0 live 0
// A field of the first element.
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: array 2: -2 made 1 gone 1 live 0
// The first element is whole.
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: may 3
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: array 3: -3 made 1 gone 1 live 0
// The last field of the last element: both elements' fields, the last
// built first.
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: may 3
// OUT-NEXT: Cnt 3
// OUT-NEXT: may 4
// OUT-NEXT: ~Cnt 3
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: array 4: -4 made 2 gone 2 live 0
//
// The variable lives through every step and ends with the loop.
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: step 2
// OUT-NEXT: step 4
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: after
// OUT-NEXT: looped 0: 2 made 1 gone 1 live 0
// OUT-NEXT: may 1
// OUT-NEXT: looped 1: -1 made 0 gone 0 live 0
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: looped 2: -2 made 1 gone 1 live 0
// OUT-NEXT: fails 0
