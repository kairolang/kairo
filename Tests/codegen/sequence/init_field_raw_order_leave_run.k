// An initializer built field by field in a local's storage (a field that
// can be neither copied nor moved, written against declaration order),
// with a field value that leaves the function. `may(at, here)` panics
// when the two are equal, so each `at` stops the build at one written
// field: the first, a middle one, the last. Exactly the fields built by
// then are destroyed, the last built first, and the value itself is never
// treated as built: its own `op finally` does not run, and the scope's end
// destroys nothing more. `made` and `gone` count constructions and
// destructions, `live` the values that still own something.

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

struct Flat { var n: i32; var p: Cnt; var m: i32; var q: Cnt }
struct Inner { var n: i32; var q: Cnt }
struct Outer { var n: i32; var pin: Inner; var c: Cnt }
struct Arr { var n: i32; var two: [Cnt; 2] }
struct Def { var n: i32; var p: Cnt; var d: Cnt = Cnt(9) }

// A destructor of its own: it runs for a value that was built, only.
class Own {
    pub var n: i32
    pub var p: Cnt
    fn op finally(self) { println(f"~Own {self.n}") }
}

// Written m, q, p, n.
fn flat(at: i32) panic(Oops) -> i32 {
    var t = Flat { m: may(at, 1), q: Cnt(may(at, 2)), p: Cnt(may(at, 3)), n: may(at, 4) }
    return t.n + t.m + t.p.id + t.q.id
}

fn owned(at: i32) panic(Oops) -> i32 {
    var o = Own { p: Cnt(may(at, 1)), n: may(at, 2) }
    return o.n + o.p.id
}

// The inner initializer is left half built, or is whole when the outer
// one is left: then it is destroyed as the one value it is.
fn nested(at: i32) panic(Oops) -> i32 {
    var o = Outer { c: Cnt(may(at, 1)), pin: Inner { q: Cnt(may(at, 2)), n: may(at, 3) }, n: may(at, 4) }
    return o.n + o.pin.n + o.pin.q.id + o.c.id
}

// An array field: the elements built so far, then the whole array.
fn array(at: i32) panic(Oops) -> i32 {
    var a = Arr { two: [Cnt(may(at, 1)), Cnt(may(at, 2))], n: may(at, 3) }
    return a.n + a.two[0].id + a.two[1].id
}

// A field left to its default is built after the written ones, so a
// value that leaves is never ahead of it.
fn defaulted(at: i32) panic(Oops) -> i32 {
    var d = Def { p: Cnt(may(at, 1)), n: may(at, 2) }
    return d.n + d.p.id + d.d.id
}

// Two locals: the first is whole when the second's build is left.
fn two_locals(at: i32) panic(Oops) -> i32 {
    var a = Inner { q: Cnt(may(at, 1)), n: may(at, 2) }
    var b = Inner { q: Cnt(may(at, 3)), n: may(at, 4) }
    return a.n + b.n
}

// Ended early on one path, so the storage carries a flag: unset while
// the build runs.
fn flagged(at: i32, early: bool) panic(Oops) -> i32 {
    var a = Inner { q: Cnt(may(at, 1)), n: may(at, 2) }
    if early {
        a.finally()
        return 0
    }

    return a.n
}

// Left to a catch arm of the same function, not out of it.
fn caught(at: i32) -> i32 {
    try {
        var a = Inner { q: Cnt(may(at, 1)), n: may(at, 2) }
        return a.n + a.q.id
    } catch e: Oops {
        return -e.code
    }
}

// In a loop: one iteration's build is left, the ones before it are over.
fn looped(at: i32) panic(Oops) -> i32 {
    var sum = 0
    for var i = 0; i < 3; i += 1 {
        var a = Inner { q: Cnt(may(at, i * 2 + 1)), n: may(at, i * 2 + 2) }
        sum += a.n
    }

    return sum
}

var fails: i32 = 0

fn report(const name: string, at: i32, r: i32) {
    println(f"{name} {at}: {r} made {made} gone {gone} live {live}")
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
        try { r = flat(at) } catch e: Oops { r = -e.code }
        report("flat", at, r)
    }

    for var at = 0; at <= 2; at += 1 {
        var r = 0
        try { r = owned(at) } catch e: Oops { r = -e.code }
        report("owned", at, r)
    }

    for var at = 0; at <= 4; at += 1 {
        var r = 0
        try { r = nested(at) } catch e: Oops { r = -e.code }
        report("nested", at, r)
    }

    for var at = 0; at <= 3; at += 1 {
        var r = 0
        try { r = array(at) } catch e: Oops { r = -e.code }
        report("array", at, r)
    }

    for var at = 0; at <= 2; at += 1 {
        var r = 0
        try { r = defaulted(at) } catch e: Oops { r = -e.code }
        report("defaulted", at, r)
    }

    for var at = 3; at <= 4; at += 1 {
        var r = 0
        try { r = two_locals(at) } catch e: Oops { r = -e.code }
        report("two locals", at, r)
    }

    var r = 0
    try { r = flagged(2, true) } catch e: Oops { r = -e.code }
    report("flagged", 2, r)
    try { r = flagged(0, true) } catch e: Oops { r = -e.code }
    report("flagged", 0, r)
    for var at = 0; at <= 2; at += 1 {
        report("caught", at, caught(at))
    }

    try { r = looped(4) } catch e: Oops { r = -e.code }
    report("looped", 4, r)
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
// Nothing leaves: every field is built, and the scope's end destroys the
// value, its fields in reverse declaration order.
// OUT:      may 1
// OUT-NEXT: may 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: may 3
// OUT-NEXT: Cnt 3
// OUT-NEXT: may 4
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: ~Cnt 3
// OUT-NEXT: flat 0: 10 made 2 gone 2 live 0
// The first written field leaves: nothing was built.
// OUT-NEXT: may 1
// OUT-NEXT: flat 1: -1 made 0 gone 0 live 0
// OUT-NEXT: may 1
// OUT-NEXT: may 2
// OUT-NEXT: flat 2: -2 made 0 gone 0 live 0
// A middle one: the field built before it is destroyed.
// OUT-NEXT: may 1
// OUT-NEXT: may 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: may 3
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: flat 3: -3 made 1 gone 1 live 0
// The last one: both, the last built first.
// OUT-NEXT: may 1
// OUT-NEXT: may 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: may 3
// OUT-NEXT: Cnt 3
// OUT-NEXT: may 4
// OUT-NEXT: ~Cnt 3
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: flat 4: -4 made 2 gone 2 live 0
//
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: ~Own 2
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: owned 0: 3 made 1 gone 1 live 0
// OUT-NEXT: may 1
// OUT-NEXT: owned 1: -1 made 0 gone 0 live 0
// Left half built: the field is destroyed, the value's destructor is not run.
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: owned 2: -2 made 1 gone 1 live 0
//
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: may 3
// OUT-NEXT: may 4
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: nested 0: 10 made 2 gone 2 live 0
// OUT-NEXT: may 1
// OUT-NEXT: nested 1: -1 made 0 gone 0 live 0
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: nested 2: -2 made 1 gone 1 live 0
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: may 3
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: nested 3: -3 made 2 gone 2 live 0
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: may 3
// OUT-NEXT: may 4
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: nested 4: -4 made 2 gone 2 live 0
//
// An array is destroyed last element first.
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: may 3
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: array 0: 6 made 2 gone 2 live 0
// OUT-NEXT: may 1
// OUT-NEXT: array 1: -1 made 0 gone 0 live 0
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: array 2: -2 made 1 gone 1 live 0
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: may 3
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: array 3: -3 made 2 gone 2 live 0
//
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: Cnt 9
// OUT-NEXT: ~Cnt 9
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: defaulted 0: 12 made 2 gone 2 live 0
// The default was not built yet.
// OUT-NEXT: may 1
// OUT-NEXT: defaulted 1: -1 made 0 gone 0 live 0
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: defaulted 2: -2 made 1 gone 1 live 0
//
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: may 3
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: two locals 3: -3 made 1 gone 1 live 0
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: may 3
// OUT-NEXT: Cnt 3
// OUT-NEXT: may 4
// OUT-NEXT: ~Cnt 3
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: two locals 4: -4 made 2 gone 2 live 0
//
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: flagged 2: -2 made 1 gone 1 live 0
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: flagged 0: 0 made 1 gone 1 live 0
//
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: caught 0: 3 made 1 gone 1 live 0
// OUT-NEXT: may 1
// OUT-NEXT: caught 1: -1 made 0 gone 0 live 0
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: caught 2: -2 made 1 gone 1 live 0
//
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: may 3
// OUT-NEXT: Cnt 3
// OUT-NEXT: may 4
// OUT-NEXT: ~Cnt 3
// OUT-NEXT: looped 4: -4 made 2 gone 2 live 0
// OUT-NEXT: fails 0
