// `move(x)` given to a C++ member whose overload only the instance of a
// generic body picks. Where it takes a `T&&`, `x` itself is bound and the value
// moves once; where it takes a `const T&`, `x` is moved into a temporary that
// the end of the call releases, not the end of the scope `x` is in.

ffi "c++" import "./inputs/takers.h"
ffi "c++" import "list"
ffi "c++" import "vector"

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
            io::println(f"free {self.id}")
        }
    }
}

fn step(const what: string) {
    io::println(f"{what}: moves={moves} dtors={dtors}")
    moves = 0
    dtors = 0
}

fn <T> push(v: *cxx::std::vector<T>, x: T) {
    v->push_back(move(x))
    step("push_back")
}

fn <T> push_local(v: *cxx::std::list<T>, x: T) {
    var y = x
    step("local")
    v->push_back(move(y))
    step("push_back of a local")
}

fn <T> read(r: *Reader<T>, x: T) {
    r->take(move(x))
    step("read")
}

fn <T> keep(k: *Keeper<T>, x: T) {
    k->take(move(x))
    step("keep")
}

fn <T> back(b: *Back<T>, x: T) {
    b->take(move(x))
    step("back")
}

fn <T> count(x: T, n: usize) -> usize {
    var v = cxx::std::vector<T>()
    v.push_back(x)
    var y = v[0]
    v.push_back(move(y))
    return v.size() + n
}

fn <T> specialized(m: *Mixed<T>, x: T) {
    m->take(move(x))
}

fn main() -> i32 {
    var v = cxx::std::vector<Tok>()
    v.reserve(4)
    push<Tok>(&v, Tok(1))
    step("push end")
    if v[0].id != 1 {
        io::println("wrong element")
    }

    var l = cxx::std::list<Tok>()
    push_local<Tok>(&l, Tok(2))
    step("push_local end")
    var r = Reader<Tok>()
    read<Tok>(&r, Tok(3))
    step("read end")
    var k = Keeper<Tok>()
    keep<Tok>(&k, Tok(4))
    step("keep end")
    var b = Back<Tok>()
    back<Tok>(&b, Tok(5))
    step("back end")

    var n: i32 = 7
    var mp     = Mixed<*i32>()
    specialized<*i32>(&mp, &n)
    if count<i32>(3, 1) != 3 || count<bool>(true, 1) != 3 {
        io::println("wrong size")
    }

    v.clear()
    l.clear()
    for var i: usize = 1; i < 6; ++i {
        if freed[i] != 1 {
            io::println(f"{i} freed {freed[i]} times")
        }
    }

    io::println("done")
    return 0
}

// OUT:      push_back: moves=1 dtors=0
// OUT-NEXT: push end: moves=0 dtors=1
// OUT-NEXT: local: moves=1 dtors=0
// OUT-NEXT: push_back of a local: moves=1 dtors=0
// OUT-NEXT: push_local end: moves=0 dtors=1
// OUT-NEXT: free 3
// OUT-NEXT: read: moves=1 dtors=1
// OUT-NEXT: read end: moves=0 dtors=1
// OUT-NEXT: free 4
// OUT-NEXT: keep: moves=1 dtors=1
// OUT-NEXT: keep end: moves=0 dtors=1
// OUT-NEXT: free 5
// OUT-NEXT: back: moves=1 dtors=1
// OUT-NEXT: back end: moves=0 dtors=1
// OUT-NEXT: free 1
// OUT-NEXT: free 2
// OUT-NEXT: done

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
