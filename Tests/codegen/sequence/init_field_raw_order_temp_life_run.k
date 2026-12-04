// The temporaries a field value makes live to the end of the declaration
// whose initializer is built in the order written, as in an initializer
// built whole: `mk(1).id` makes a `Tmp` that is destroyed only after every
// field is built, the last made first. A field value that leaves mid-build
// destroys the fields built so far and the temporaries made so far, each
// the reverse of the order it was made in. A borrowed temporary is
// destroyed with its statement, before the temporaries its fields made.
// `made` and `gone` count constructions and destructions of both classes,
// `live` the values that still own something.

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

class Tmp {
    pub var id: i32 = 0
    fn Tmp(self, id: i32) { self.id = id; live += 1; made += 1; println(f"Tmp {id}") }
    @move fn Tmp(self, other: Self) { self.id = other.id; other.id = 0 }
    fn op finally(self) {
        if self.id > 0 { live -= 1; gone += 1; println(f"~Tmp {self.id}") }
        self.id = 0
    }
}

fn mk(id: i32) -> Tmp {
    return Tmp(id)
}

struct Oops { var code: i32 }

fn say(x: i32) -> i32 {
    println(f"say {x}")
    return x
}

fn may(at: i32, here: i32) panic(Oops) -> i32 {
    println(f"may {here}")
    if at == here { panic Oops { code: here } }
    return here
}

// Declared n, p, q.
struct Two { var n: i32; var p: Cnt; var q: Cnt }

fn show(const t: Two) -> i32 {
    println("show")
    return t.n + t.p.id + t.q.id
}

// Written q, p, n: built field by field.
fn built(at: i32) panic(Oops) -> i32 {
    var t = Two { q: Cnt(mk(1).id), p: Cnt(mk(2).id), n: may(at, 3) }
    println("built")
    return t.n + t.p.id + t.q.id
}

// Written in declaration order: built whole, the same lifetimes.
fn whole() -> i32 {
    var t = Two { n: 3, p: Cnt(mk(2).id), q: Cnt(mk(1).id) }
    println("built")
    return t.n + t.p.id + t.q.id
}

fn borrowed() -> i32 {
    var r = show(Two { q: Cnt(mk(1).id), p: Cnt(mk(2).id), n: say(3) })
    println("end")
    return r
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
    var r = 0
    try { r = built(0) } catch e: Oops { r = -e.code }
    report("built 0", r)
    try { r = built(3) } catch e: Oops { r = -e.code }
    report("built 3", r)
    report("whole", whole())
    report("borrowed", borrowed())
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
// Every field first, then the temporaries, the last made first.
// OUT:      Tmp 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: Tmp 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: may 3
// OUT-NEXT: ~Tmp 2
// OUT-NEXT: ~Tmp 1
// OUT-NEXT: built
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: built 0: 6 made 4 gone 4 live 0
// Left at the last field: the fields and the temporaries, interleaved,
// the reverse of the order they were made in.
// OUT-NEXT: Tmp 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: Tmp 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: may 3
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: ~Tmp 2
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: ~Tmp 1
// OUT-NEXT: built 3: -3 made 4 gone 4 live 0
// OUT-NEXT: Tmp 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: Tmp 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: ~Tmp 1
// OUT-NEXT: ~Tmp 2
// OUT-NEXT: built
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: whole: 6 made 4 gone 4 live 0
// OUT-NEXT: Tmp 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: Tmp 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: say 3
// OUT-NEXT: show
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: ~Tmp 2
// OUT-NEXT: ~Tmp 1
// OUT-NEXT: end
// OUT-NEXT: borrowed: 6 made 4 gone 4 live 0
// OUT-NEXT: fails 0
