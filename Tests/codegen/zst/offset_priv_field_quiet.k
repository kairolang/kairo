// A record that mixes `priv` and `pub` fields has no standard layout in C++,
// and one that also keeps a zero-sized field asks the backend for its field
// offsets. Those are the compiler's questions, so none of them is reported as
// a C533W against the program: not for a record of its own, not for a
// library one a call builds over it (`min` of an iterator).

import builtin::base::cmp::*
import std::iter::*

pub struct Marker { }

pub class Plain {
    priv var a: i64
    pub var  m: Marker
    pub var  b: i64

    pub fn Plain(self) {
        self.a = 1
        self.b = 2
    }

    pub fn sum(self) -> i64 {
        return self.a + self.b
    }
}

pub class <T impl Copy> Mixed {
    priv var a: T
    pub var  m: Marker
    pub var  b: T

    pub fn Mixed(self, a: T, b: T) {
        self.a = a
        self.b = b
    }

    pub fn first(self) -> T {
        return self.a
    }
}

pub class Ranked {
    priv var state: u64
    pub var  rank:  i64

    pub fn Ranked(self, rank: i64) {
        self.state = 1
        self.rank  = rank
    }

    @move pub fn Ranked(self, other: Self) {
        self.state  = other.state
        self.rank   = other.rank
        other.state = 0
    }

    pub fn op <=> (const self, const o: Ranked) -> Ordering {
        return self.rank <=> o.rank
    }
}

fn main() -> i32 {
    var p   = Plain()
    var x   = Mixed<i64>(3, 4)
    var *pm = &p.m
    var *xm = &x.m
    if unsafe (pm as usize) != unsafe ((&p) as usize) + 8 {
        return 1
    }

    if unsafe (xm as usize) != unsafe ((&x) as usize) + 8 {
        return 2
    }

    if p.sum() != 3 || x.first() != 3 {
        return 3
    }

    var a: [Ranked]
    a.push(Ranked(2))
    a.push(Ranked(1))
    var lo? = iter(a.drain(0..a.size())).min()
    if lo? {
        return if lo.rank == 1 => 0 else => 4
    }

    return 5
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{C533|offsetof|__kairo_zk|error}}
// RUN: %t.exe
// denied, it is still no error of the program's
// RUN: rm -rf %t.d2
// RUN: { %kairo -E C533 %s -o %t2.exe --cache-dir %t.d2 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: test -x %t2.exe
