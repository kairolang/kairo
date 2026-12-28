// A value moved into an argument of '@create' is handed over once, whichever
// operand after it panics and wherever the '@create' stands: in a 'try', an
// argument, a 'return', a record field, a generic body. Buf's move is
// member-wise, Own's empties what it moves from.

import std::io::println

var ended: string = ""

class Buf {
    pub var n: i32

    fn Buf(self, n: i32) {
        self.n = n
    }

    @move fn Buf(self, other: Self) = default

    fn op finally(self) {
        if self.n != 0 {
            ended += f" ~{self.n}"
        }
    }
}

class Own {
    pub var n: i32

    fn Own(self, n: i32) {
        self.n = n
    }

    @move fn Own(self, other: Self) {
        self.n  = other.n
        other.n = 0
    }

    fn op finally(self) {
        if self.n != 0 {
            ended += f" ~{self.n}"
        }
    }
}

class Read {
    pub var k: i32

    fn Read(self, b: Buf, k: i32) {
        self.k = b.n + k
    }

    fn Read(self, b: Own, k: i32) {
        self.k = b.n + k
    }

    fn Read(self, a: Buf, k: i32, b: Buf) {
        self.k = a.n + b.n + k
    }

    fn Read(self, a: Buf, b: Own, k: i32) {
        self.k = a.n + b.n + k
    }
}

struct Pair {
    pub var p: *Read
    pub var j: i32
}

struct Bad {
    var c: i32
}

fn may(n: i32) panic(Bad) -> i32 {
    if n > 50 {
        panic Bad { c: n }
    }

    return n
}

fn drop(p: *Read, j: i32) -> i32 {
    var r = p->k + j
    @destroy p
    return r
}

fn in_try(n: i32) -> i32 {
    var b = Buf(5)
    try {
        var *p = @create Read(b, ({ b = Buf(0); may(n) }))
        return drop(p, 0)
    } catch e: Bad {
        return e.c
    }
}

fn in_block(n: i32) panic(Bad) -> i32 {
    var b  = Buf(5)
    var *p = @create Read(b, ({ b = Buf(0); may(n) }))
    return drop(p, 0)
}

fn emptied(n: i32) panic(Bad) -> i32 {
    var b  = Own(5)
    var *p = @create Read(b, ({ b = Own(6); may(n) }))
    return drop(p, b.n)
}

fn two(n: i32) panic(Bad) -> i32 {
    var a  = Buf(1)
    var b  = Own(2)
    var *p = @create Read(a, b, ({ a = Buf(0); b = Own(0); may(n) }))
    return drop(p, 0)
}

fn around(n: i32) panic(Bad) -> i32 {
    var a  = Buf(1)
    var b  = Buf(2)
    var *p = @create Read(a, ({ a = Buf(0); may(n) }), b)
    return drop(p, 0)
}

fn argument(n: i32) panic(Bad) -> i32 {
    var b = Buf(5)
    return drop(@create Read(b, ({ b = Buf(0); may(n) })), may(1))
}

fn made(n: i32) panic(Bad) -> *Read {
    var b = Buf(5)
    return @create Read(b, ({ b = Buf(0); may(n) }))
}

fn returned(n: i32) panic(Bad) -> i32 {
    return drop(made(n), 0)
}

fn field(n: i32) panic(Bad) -> i32 {
    var b = Buf(5)
    var x = Pair { p: @create Read(b, ({ b = Buf(0); may(n) })), j: may(2) }
    return drop(x.p, x.j)
}

fn <T> generic(const t: T, n: i32) panic(Bad) -> i32 {
    var b  = Buf(5)
    var *p = @create Read(b, ({ b = Buf(0); may(n) }))
    return drop(p, 0)
}

fn row(const name: string, got: i32) {
    println(f"{name}: {got}{ended}.")
    ended = ""
}

fn main() -> i32 {
    for n in [4, 60] {
        row("in try", in_try(n))
        row("in block", try in_block(n) catch e: Bad => e.c)
        row("emptied", try emptied(n) catch e: Bad => e.c)
        row("two", try two(n) catch e: Bad => e.c)
        row("around", try around(n) catch e: Bad => e.c)
        row("argument", try argument(n) catch e: Bad => e.c)
        row("returned", try returned(n) catch e: Bad => e.c)
        row("field", try field(n) catch e: Bad => e.c)
        row("generic", try generic(1, n) catch e: Bad => e.c)
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: in try: 9 ~5.
// CHECK-NEXT: in block: 9 ~5.
// CHECK-NEXT: emptied: 15 ~5 ~6.
// CHECK-NEXT: two: 7 ~2 ~1.
// CHECK-NEXT: around: 7 ~2 ~1.
// CHECK-NEXT: argument: 10 ~5.
// CHECK-NEXT: returned: 9 ~5.
// CHECK-NEXT: field: 11 ~5.
// CHECK-NEXT: generic: 9 ~5.
// CHECK-NEXT: in try: 60 ~5.
// CHECK-NEXT: in block: 60 ~5.
// CHECK-NEXT: emptied: 60 ~5 ~6.
// CHECK-NEXT: two: 60 ~2 ~1.
// CHECK-NEXT: around: 60 ~1 ~2.
// CHECK-NEXT: argument: 60 ~5.
// CHECK-NEXT: returned: 60 ~5.
// CHECK-NEXT: field: 60 ~5.
// CHECK-NEXT: generic: 60 ~5.
