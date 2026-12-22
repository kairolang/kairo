// An array-of-arrays field is initialized by one whole write in its
// constructor, as a one-dimensional one is: the mem-initializer braces the
// elements per dimension, and the slot builds the innermost values in storage
// order. Each element is built once and destroyed once.

var live:  i32 = 0
var order: i64 = 0

class Probe {
    pub var v: i32
    pub fn Probe(self, v: i32) {
        self.v = v
        live += 1
        order = order * 10 + (v as i64)
    }

    @move
    fn Probe(self, other: Self) {
        self.v  = other.v
        other.v = 0
        live += 1
    }

    fn op finally(self) {
        live -= 1
    }
}

class Grid {
    pub var   g: [[i32; 2]; 2]
    pub const k: [[[i32; 2]; 1]; 2]
    pub fn Grid(self, x: i32) {
        self.g = [[x, x + 1], [x + 2, x + 3]]
        self.k = [[[5, 6]], [[7, 8]]]
    }
}

class Copied {
    pub var g: [[i32; 2]; 2]
    pub fn Copied(self, const src: Grid) {
        self.g = src.g
    }
}

class Rack {
    pub var p:   [[Probe; 2]; 2]
    pub var tag: i32             = 0
    pub fn Rack(self) {
        self.p   = [[Probe(1), Probe(2)], [Probe(3), Probe(4)]]
        self.tag = self.p[1][1].v
    }
}

class <T> Square {
    pub var a: [[T; 2]; 2]
    pub fn Square(self, const x: T) {
        self.a = [[x, x], [x, x]]
    }
}

class Fixed {
    pub var g: [[i32; 2]; 2]
    pub eval fn Fixed(self) {
        self.g = [[9, 8], [7, 6]]
    }
}

fn run() -> i32 {
    var a = Grid(1)
    if a.g[0][0] != 1 || a.g[0][1] != 2 || a.g[1][0] != 3 || a.g[1][1] != 4 {
        return 1
    }

    if a.k[0][0][1] != 6 || a.k[1][0][0] != 7 {
        return 2
    }

    var b = Copied(a)
    if b.g[1][0] != 3 || a.g[1][0] != 3 {
        return 3
    }

    var r = Rack()
    if order != 1234 || live != 4 || r.tag != 4 {
        return 4
    }

    if r.p[0][0].v != 1 || r.p[0][1].v != 2 || r.p[1][0].v != 3 || r.p[1][1].v != 4 {
        return 5
    }

    var s = Square<i32>(11)
    if s.a[1][1] != 11 {
        return 6
    }

    eval FIXED = Fixed()
    if FIXED.g[1][0] != 7 {
        return 7
    }

    return 0
}

fn main() -> i32 {
    var r = run()
    if r != 0 {
        return r
    }

    return if (live == 0) => (0) else => 100
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
