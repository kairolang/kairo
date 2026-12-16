// A call on a value only the instance types (`w.at()->rv()` on a C++ template
// over U) gives its result as it is when it cannot panic: a C++ `T&&` is not
// moved from, a value is built in place, and `->` reads through `op ->`. Where
// an operator or a subscript on it panics, it is an error.

ffi "c++" import "untyped_value.h"

import std

struct Bad {
    var c: i32
}

class Loud {
    pub var n: i32 = 1
    pub fn Loud(self, k: i32) {
        self.n = k
        std::println(f"ctor {k}")
    }

    @move fn Loud(self, other: Self) {
        self.n = other.n
        std::println(f"move {self.n}")
    }

    fn op finally(self) {
        std::println(f"dtor {self.n}")
    }

    pub fn val(const self) -> i32 {
        return self.n
    }
}

class Maker {
    pub fn Maker(self) { }
    pub fn d(const self) -> Loud {
        return Loud(6)
    }
}

class Cell {
    pub var v: i32 = 4
    pub fn Cell(self) { }
    pub fn m(const self) -> i32 {
        return 5
    }

    pub fn bad(const self) panic(Bad) -> i32 {
        panic Bad { c: 2 }
    }
}

// Its own m panics, the one `->` reads does not; with bad it is the reverse.
class Box {
    pub var c: Cell
    pub fn Box(self) { }
    pub fn op ->(self) -> *Cell {
        return &self.c
    }

    pub fn m(const self) panic(Bad) -> i32 {
        panic Bad { c: 1 }
    }

    pub fn bad(const self) -> i32 {
        return 0
    }
}

class Ops {
    pub fn Ops(self) { }
    pub fn op +(const self, k: i32) panic(Bad) -> i32 {
        panic Bad { c: k }
    }

    pub fn op [](const self, k: i32) panic(Bad) -> i32 {
        panic Bad { c: k }
    }
}

class Plain {
    pub fn Plain(self) { }
    pub fn m(const self) -> i32 {
        return 1
    }

    pub fn op +(const self, k: i32) -> i32 {
        return k
    }

    pub fn op [](const self, k: i32) -> i32 {
        return k * 10
    }
}

fn <U> not_moved(w: *Hold<U>) -> i32 {
    w->at()->rv()
    return w->at()->n()
}

fn <U> elided(const w: Hold<U>) -> i32 {
    return w.at()->nb().n
}

fn <U> in_place(const w: Hold<U>) -> i32 {
    var x = w.at()->d()
    return x.val()
}

fn <U> arrow(const w: Hold<U>) -> i32 {
    var b = w.get()
    return b->m()
}

fn <U> arrow_bad(const w: Hold<U>) -> i32 {
    var b = w.get()
    return b->bad()
}

fn <U> forwarded(const w: Hold<U>) -> i32 {
    w.call_m()
    return 1
}

fn <U> plus(const w: Hold<U>) -> i32 {
    var x = w.get() + 2
    return 1
}

fn <U> index(const w: Hold<U>) -> i32 {
    var x = w.get()[3]
    return 1
}

fn main() -> i32 {
    var h = Hold<Cxx>()
    std::println(f"not_moved {not_moved(&h)}")
    std::println(f"elided {elided(h)}")
    std::println(f"in_place {in_place(Hold<Maker>())}")
    std::println(f"arrow {arrow(Hold<Box>())}")
    var p = Hold<Plain>()
    std::println(f"plain {forwarded(p) + plus(p) + index(p)}")
    eval if defined!(ARROW) {
        arrow_bad(Hold<Box>())
    }

    eval if defined!(PLUS) {
        plus(Hold<Ops>())
    }

    eval if defined!(INDEX) {
        index(Hold<Ops>())
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: { %kairo %s -DARROW --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=ARROW --implicit-check-not="error ["
// RUN: { %kairo %s -DPLUS -o %t.bad.exe 2>&1 || true; } | %FileCheck %s --check-prefixes=BAD,PLUS
// RUN: { %kairo %s -DINDEX -o %t.bad.exe 2>&1 || true; } | %FileCheck %s --check-prefixes=BAD,INDEX
// CHECK: not_moved 7
// CHECK-NEXT: elided 4
// CHECK-NEXT: ctor 6
// CHECK-NEXT: dtor 6
// CHECK-NEXT: in_place 6
// CHECK-NEXT: arrow 5
// CHECK-NEXT: plain 3
// ARROW: error [SC221E]: unhandled panic: in 'arrow_bad<Box>' this calls 'bad' of 'Cell', which may panic with 'Bad'
// BAD: error [CL001E]: static assertion failed{{.*}}: this call may panic here, and nothing handles the error
// PLUS: in instantiation of function template specialization '{{.*}}plus<{{.*}}Ops>' requested here
// INDEX: in instantiation of function template specialization '{{.*}}index<{{.*}}Ops>' requested here
