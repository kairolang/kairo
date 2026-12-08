// `x ?? y` whose result is only read in place borrows its operands: the
// receiver of a `const self` method, an argument to a `const` parameter, the
// base of a field read, a `string` hole of an f-string. Neither operand moves
// and nothing is copied, so both stay usable afterwards, a local read again
// later or in the next loop iteration included, and a closure's capture is
// still there on its next call. `Res` counts its moves; a borrow makes none.
// A temporary right operand lives to the end of the full expression, also
// when a later argument with an effect makes the call bind the first one
// ahead. A receiver in a `for` header, and one bound ahead of a later
// argument with an effect, is still the operand chosen, not a copy of it.

import std::io::println

var moves = 0
var bumps = 0

class Res {
    pub var id: i32
    pub fn Res(self, id: i32) { self.id = id }
    @move fn Res(self, other: Self) { self.id = other.id; other.id = 0; moves += 1 }
    pub fn get(const self) -> i32 { return self.id }
    pub fn plus(const self, k: i32) -> i32 { return self.id + k }
}

class Named {
    pub var name: string
    pub var n: i32 = 7
    pub fn Named(self, name: string) { self.name = name }
}

class Holder {
    pub var s: string?  = null
    pub var t: string   = "fallback"
    pub var u: string?  = null
    pub var a: Res?     = null
    pub var b: Res      = Res(2)
    pub var p: Named?   = null
    pub var q: Named    = Named("quux")
    fn Holder(self) { }
}

var ga: Res? = null
var gb = Res(20)

fn len_of(const s: string) -> usize { return s.size() }
fn id_of(const r: Res) -> i32 { return r.get() }
fn bump() -> i32 { bumps += 1; return bumps }
fn pair(const s: string, n: i32) -> usize { return s.size() + n as usize }

fn main() -> i32 {
    var h = Holder()
    h.s = "hello"
    println(f"{(h.s ?? h.t).size()} {len_of(h.s ?? h.t)}")
    h.s = null
    println(f"{(h.s ?? h.t).size()} {len_of(h.s ?? h.t)}")
    println(f"{(h.s ?? "tmp").size()} {len_of(h.s ?? "four")}")
    h.u = "uu"
    println(f"{(h.s ?? h.u ?? "c").size()} {(h.s ?? h.s ?? "cc").size()}")
    println(f"{(h.p ?? h.q).name.size()} {(h.p ?? h.q).n}")
    println(f"{h.s ?? h.t}|{h.u ?? "none"}|{h.s ?? "lit"}")

    moves = 0
    println(f"{(h.a ?? h.b).get()} {id_of(h.a ?? h.b)} {(h.a ?? h.b).id}")
    h.a = Res(1)
    moves = 0
    var got = (h.a ?? h.b).get() + id_of(h.a ?? h.b) + (h.a ?? h.b).id
    println(f"{got} {moves}")

    println(f"{pair(h.s ?? "abc", bump())} {bumps}")
    println(f"{h.t} {h.u?.size() ?? 0} {h.b.get()} {h.a?.get() ?? -1} {h.q.name}")

    var steps = 0
    for var k = (h.s ?? h.t).size(); k > 0; --k {
        steps += 1
    }

    moves = 0
    var gp = (ga ?? gb).plus(bump())
    println(f"{steps} {gp} {moves} {gb.get()}")

    var r: string? = "xyz"
    var e: string = "e"
    var n: usize = 0
    for var i = 0; i < 3; ++i {
        n += (r ?? e).size()
    }

    println(f"{n} {(r ?? e).size()} {e.size()}")
    var c = fn ()|r| -> usize { return (r ?? "").size() }
    println(f"{c()} {c()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      5 5
// CHECK-NEXT: 8 8
// CHECK-NEXT: 3 4
// CHECK-NEXT: 2 2
// CHECK-NEXT: 4 7
// CHECK-NEXT: fallback|uu|lit
// CHECK-NEXT: 2 2 2
// CHECK-NEXT: 3 0
// CHECK-NEXT: 4 1
// CHECK-NEXT: fallback 2 2 1 quux
// CHECK-NEXT: 8 22 0 20
// CHECK-NEXT: 9 3 1
// CHECK-NEXT: 3 3
