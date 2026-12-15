// `move(x)` of a local given to a C++ `T&&` parameter: the parameter binds
// `x`, so a callee that takes the value moves it once, and no temporary is
// moved into or destroyed on the way. `x` is moved-from, and its destructor
// runs once at the end of its scope whether or not the callee took the
// value: each resource is released exactly once. A callee that hands its
// parameter back still gets a temporary, the result may replace `x`.

ffi "c++" import "./inputs/sinks.h"
ffi "c++" import "vector"
ffi "c++" import "utility"

import std::io

var moves: i32       = 0
var dtors: i32       = 0
var freed: [i32; 16]

class Tok {
    pub var id: i64

    pub fn Tok(self, id: i64) {
        self.id = id
    }

    @move pub fn Tok(self, other: Self) {
        self.id  = other.id
        other.id = -1
        moves += 1
    }

    pub fn op finally(self) {
        dtors += 1
        if self.id >= 0 {
            freed[self.id as usize] += 1
        }
    }
}

fn step(const what: string) {
    io::println(f"{what}: moves={moves} dtors={dtors}")
    moves = 0
    dtors = 0
}

fn containers() {
    var v = cxx::std::vector<Tok>()
    v.reserve(8)
    var a = Tok(0)
    v.push_back(move(a))
    step("push_back(move)")
    var b = Tok(1)
    v.emplace_back(move(b))
    step("emplace_back(move)")
    var c = Tok(2)
    v.push_back(c)
    step("push_back")
    v.push_back(Tok(3))
    step("push_back(prvalue)")
    if v.size() != 4 || v[0].id != 0 || v[1].id != 1 || v[3].id != 3 {
        io::println("wrong elements")
    }
}

fn by_parameter(t: Tok) {
    var s = Sink<Tok>(move(t))
    step("constructor(move)")
    if s.held.id != 4 {
        io::println("wrong sink")
    }
}

fn untaken() {
    var a = Tok(5)
    look(move(a))
    step("look(move)")
    var b = Tok(6)
    take_if(false, move(b))
    step("take_if(false)")
    var c = Tok(7)
    take_if(true, move(c))
    step("take_if(true)")
}

fn reused() {
    var a = Tok(8)
    look(move(a))
    a = Tok(9)
    if a.id != 9 {
        io::println("wrong value after the reuse")
    }

    var b = Tok(10)
    b = Pass<Tok>::through(move(b))
    if b.id != 10 {
        io::println("wrong value handed back")
    }
}

// an element stays a temporary: the vector shifts the storage it is in
fn element() {
    var v = cxx::std::vector<Tok>()
    v.reserve(8)
    v.push_back(Tok(11))
    v.push_back(Tok(12))
    var unsafe *d = v.data()
    v.insert(v.cbegin(), unsafe (move(*(d + 1))))
    if v[0].id != 12 || v[1].id != 11 || v[2].id != -1 {
        io::println("wrong element moved")
    }
}

fn main() -> i32 {
    containers()
    step("containers end")
    by_parameter(Tok(4))
    step("by_parameter end")
    untaken()
    step("untaken end")
    reused()
    element()
    for var i: usize = 0; i < 13; ++i {
        if freed[i] != 1 {
            io::println(f"{i} freed {freed[i]} times")
        }
    }

    io::println("done")
    return 0
}

// OUT: push_back(move): moves=1 dtors=0
// OUT-NEXT: emplace_back(move): moves=1 dtors=0
// OUT-NEXT: push_back: moves=1 dtors=0
// OUT-NEXT: push_back(prvalue): moves=1 dtors=1
// OUT-NEXT: containers end: moves=0 dtors=7
// OUT-NEXT: constructor(move): moves=1 dtors=0
// OUT-NEXT: by_parameter end: moves=0 dtors=2
// OUT-NEXT: look(move): moves=0 dtors=0
// OUT-NEXT: take_if(false): moves=0 dtors=0
// OUT-NEXT: take_if(true): moves=1 dtors=1
// OUT-NEXT: untaken end: moves=0 dtors=3
// OUT-NEXT: done

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
