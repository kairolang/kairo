// A `??` whose result is only read in place borrows through a `?.` chain
// that ends in a field: when every test holds the value is that field, read
// where it is, else the right operand; nothing is moved or copied. Covered:
// one `?.`, a field path after it, two `?.` steps, a last field that is
// itself nullable, `?->` through a pointer, a field of `self` before the
// `?.`, a null base and a null middle step taking the right operand, a
// chained `??`, a loop, a `const` base, the receiver of a `const self`
// method, a `const` argument, a field read and an f-string hole. `Res`
// cannot be copied and counts its moves and drops: the borrows make
// neither, and a temporary right operand is dropped once, only when it was
// chosen. Also: a receiver in a `for` header, a receiver bound ahead of a
// later argument with an effect (a global base), a parenthesized base, a
// place on the left of a `?.` chain in one `??` chain, and a generic body
// whose payload does not depend on its parameter.

import std::io::println

var moves = 0
var drops = 0
var bumps = 0

class Res {
    pub var id: i32
    pub var live: bool = true
    pub fn Res(self, id: i32) { self.id = id }
    @move
    fn Res(self, other: Self) {
        self.id = other.id
        other.live = false
        moves += 1
    }
    pub fn get(const self) -> i32 { return self.id }
    pub fn plus(const self, k: i32) -> i32 { return self.id + k }
    fn op finally(self) {
        if self.live { drops += 1 }
    }
}

class Inner {
    pub var label: string = "in"
    pub var r: Res = Res(5)
    fn Inner(self) { }
}

class Named {
    pub var name: string = "alice"
    pub var nick: string? = null
    pub var tag: Res = Res(7)
    pub var box: Inner = Inner()
    pub var inner: Inner? = null
    fn Named(self) { }
}

class Wrap {
    pub var p: Named? = null
    fn Wrap(self) { }
    pub fn len(const self) -> usize { return (self.p?.name ?? "self").size() }
}

var gn: Named? = null

fn bump() -> i32 { bumps += 1; return bumps }
fn <T> glen(const p: Named?, x: T) -> usize { return (p?.name ?? "gen").size() }
fn len_of(const s: string) -> usize { return s.size() }
fn id_of(const r: Res) -> i32 { return r.get() }
fn temp_rhs(const p: Named?) -> i32 { return (p?.tag ?? Res(9)).get() }

fn main() -> i32 {
    var n = Named()
    n.nick = "al"
    n.box.label = "boxed"
    n.box.r.id = 3
    var i = Inner()
    i.label = "deep"
    i.r.id = 4
    n.inner = i
    var p: Named? = n
    var q: Named? = Named()
    var none: Named? = null
    var m = Named()
    var pm: *Named? = &m
    var fb = Res(1)
    var dflt: string = "default"
    var w = Wrap()
    var wl = w.len()
    w.p = Named()
    println(f"{wl} {w.len()}")

    moves = 0
    drops = 0
    println(f"{(p?.name ?? dflt).size()} {len_of(p?.name ?? "x")} {p?.name ?? "x"}")
    println(f"{(none?.name ?? dflt).size()} {len_of(none?.name ?? "xy")} {none?.name ?? "nil"}")
    println(f"{(p?.box.label ?? "").size()} {(p?.inner?.label ?? "-").size()} {(p?.nick ?? "").size()}")
    println(f"{(none?.box.label ?? "").size()} {(none?.inner?.label ?? "-").size()} {(none?.nick ?? "").size()}")
    println(f"{(q?.inner?.label ?? "mid").size()} {(q?.nick ?? "nn").size()} {(pm?->name ?? "").size()}")
    println(f"{(none?.nick ?? p?.nick ?? "c").size()} {(q?.nick ?? none?.name ?? "ccc").size()}")
    println(f"{(p?.tag ?? fb).get()} {id_of(p?.inner?.r ?? fb)} {(p?.box.r ?? fb).id} {(none?.tag ?? fb).get()}")
    var total: usize = 0
    for var k = 0; k < 3; ++k {
        total += (p?.name ?? dflt).size()
    }

    println(f"{total} {moves} {drops}")
    println(f"{temp_rhs(none)} {temp_rhs(p)} {moves} {drops}")
    println(f"{p?.name.size() ?? 0} {p?.tag.get() ?? 0} {p?.nick?.size() ?? 0} {fb.get()} {dflt}")

    var steps = 0
    for var k = (p?.name ?? "").size(); k > 0; --k {
        steps += 1
    }

    gn = Named()
    moves = 0
    var gp = (gn?.tag ?? fb).plus(bump())
    var pb = ((p)?.name ?? "").size()
    var mx = (m.nick ?? p?.name ?? "").size()
    println(f"{steps} {gp} {pb} {mx} {glen(p, 1)} {glen(none, 1)} {moves}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      4 5
// CHECK-NEXT: 5 5 alice
// CHECK-NEXT: 7 2 nil
// CHECK-NEXT: 5 4 2
// CHECK-NEXT: 0 1 0
// CHECK-NEXT: 3 2 5
// CHECK-NEXT: 2 3
// CHECK-NEXT: 7 4 3 1
// CHECK-NEXT: 15 0 0
// CHECK-NEXT: 9 7 0 1
// CHECK-NEXT: 5 7 2 1 default
// CHECK-NEXT: 5 8 5 5 5 3 0
