// A `return`, `break` or `continue` inside a statement expression that is a
// variant's payload field leaves the enclosing function or loop, as it does
// anywhere else (language/operators.mdx, Statement Expressions). A payload
// with a field that has a destructor is built in a lambda by the backend,
// so such a field is computed into a local first. The same holds for the
// value of a `return` and a `panic` in a panicking function, whose result
// is built the same way, and for an operand of `@create`, whose block is
// allocated before its operands run. A `yield` in such a field suspends
// the generator as it does anywhere else. A local moved into a field
// written before the jump, or before a call that panics or a `try`, is
// not lost: where control leaves, its value is destroyed once. `live` counts Res objects alive: every path ends with
// none, and none is destroyed twice (`dbl`).

import std::io::println

var live: i32 = 0
var dbl:  i32 = 0

class Res {
    pub var id: i32 = 0
    fn Res(self) { }
    fn Res(self, id: i32) { self.id = id; live += 1 }
    @move fn Res(self, other: Self) { self.id = other.id; other.id = 0 }
    fn op finally(self) {
        if self.id == -77 { dbl += 1 }
        if self.id > 0 { live -= 1 }
        self.id = -77
    }
}

struct Oops { var code: i32 }
enum Held { Empty, Owned { a: Res, n: i32 } }
enum HeldR { Empty, Owned { n: i32, a: Res } }

class W {
    pub var t: Res
    pub var n: i32 = 0
    fn W(self, t: Res, n: i32) { self.t = t; self.n = n }
}

fn id_of(h: Held) -> i32 = match h {
    case .Owned(var a, var n) => a.id * 10 + n
    case .Empty => -1
}

// a plain function, the jump after a field that moves a local
fn plain(c: bool) -> i32 {
    var r = Res(8)
    var h = Held::Owned { a: r, n: ({ if c { return 5 }; (1); }) }
    return id_of(h)
}

// a call that can panic, and a `try`, after the move
fn p(c: bool) panic(Oops) -> i32 {
    if c { panic Oops { code: 1 } }
    return 2
}

fn held_call(c: bool) panic(Oops) -> i32 {
    var r = Res(8)
    var h = Held::Owned { a: r, n: p(c) }
    return id_of(h)
}

fn plain_try(c: bool) -> i32 {
    var r = Res(8)
    var h = Held::Owned { a: r, n: try p(c) catch => 5 }
    return id_of(h)
}

// the jump in the first field written, the payload's second
fn plain_rev(c: bool) -> i32 {
    var h = HeldR::Owned { n: ({ if c { return 6 }; (2); }), a: Res(3) }
    return 32
}

// a panicking function: the payload, a returned value, a panic payload
fn panicky(c: bool) panic(Oops) -> i32 {
    var r = Res(8)
    var h = Held::Owned { a: r, n: ({ if c { return 5 }; (1); }) }
    return id_of(h)
}

fn ret_value(c: bool) panic(Oops) -> i32 {
    return ({ if c { return 5 }; (1); })
}

fn panic_value(c: bool) panic(Oops) -> i32 {
    panic Oops { code: ({ if c { return 9 }; (4); }) }
}

fn panic_held(c: bool) panic(Oops) -> i32 {
    panic Oops { code: p(c) }
}

// `break` and `continue` of the loop around the construction
fn loops(c: bool) -> i32 {
    var s: i32 = 0
    for var i: i32 = 0; i < 3; ++i {
        var h = Held::Owned {
            a: Res(i + 1),
            n: ({ if c && i == 1 { break }; if c && i == 0 { continue }; (i); }),
        }
        s += id_of(h)
    }
    return s
}

// a loop inside the field keeps its own `break`; a closure its own `return`
fn inner(c: bool) -> i32 {
    var h = Held::Owned {
        a: Res(4),
        n: ({
            var k: i32 = 0
            while true { k += 1; if k == 3 { break } }
            var f = fn (x: i32) -> i32 { if x > 0 { return x }; return 0 }
            (k + f(if c => 1 else => 0));
        }),
    }
    return id_of(h)
}

// a `@create` operand that returns, after one that moves a local: the block
// is allocated after it (the IR lines), so the return leaves none behind
fn created(c: bool) -> i32 {
    var r = Res(5)
    var *p = @create W(r, ({ if c { return 7 }; (2); }))
    var n = p->t.id * 10 + p->n
    @destroy p
    return n
}

// the `??` arm returns
fn coalesced(q: i32?, c: bool) -> i32 {
    var h = Held::Owned { a: Res(3), n: q ?? ({ if c { return 4 }; (0); }) }
    return id_of(h)
}

// `break outer` from the inner of two loops
fn labeled(c: bool) -> i32 {
    var s: i32 = 0
    outer: for var i: i32 = 0; i < 3; ++i {
        for var j: i32 = 0; j < 2; ++j {
            var h = Held::Owned {
                a: Res(i + 1),
                n: ({ if c && i == 1 { break outer }; (j); }),
            }
            s += id_of(h)
        }
    }
    return s
}

// a generator suspends inside the field
fn gen(n: i32) -> yield i32 {
    var h = Held::Owned { a: Res(2), n: ({ yield 9; (n); }) }
    yield id_of(h)
}

fn generated() -> i32 {
    var s: i32 = 0
    for v in gen(3) {
        s = s * 100 + v
    }
    return s
}

fn caught(c: bool, which: i32) -> i32 {
    var v: i32 = -1
    try {
        if which == 0 { v = panicky(c) }
        if which == 1 { v = ret_value(c) }
        if which == 2 { v = panic_value(c) }
        if which == 3 { v = held_call(c) }
        if which == 4 { v = panic_held(c) }
    } catch e: Oops {
        v = -100 - e.code
    }
    return v
}

fn main() -> i32 {
    println(f"plain {plain(false)} {plain(true)}")
    println(f"plain_rev {plain_rev(false)} {plain_rev(true)}")
    println(f"held_call {caught(false, 3)} {caught(true, 3)}")
    println(f"plain_try {plain_try(false)} {plain_try(true)}")
    println(f"panicky {caught(false, 0)} {caught(true, 0)}")
    println(f"ret_value {caught(false, 1)} {caught(true, 1)}")
    println(f"panic_value {caught(false, 2)} {caught(true, 2)}")
    println(f"panic_held {caught(false, 4)} {caught(true, 4)}")
    println(f"loops {loops(false)} {loops(true)}")
    println(f"inner {inner(false)} {inner(true)}")
    println(f"created {created(false)} {created(true)}")
    println(f"coalesced {coalesced(9, true)} {coalesced(null, true)}")
    println(f"labeled {labeled(false)} {labeled(true)}")
    println(f"generated {generated()}")
    println(f"live={live} dbl={dbl}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR
// CHECK: plain 81 5
// CHECK-NEXT: plain_rev 32 6
// CHECK-NEXT: held_call 82 -101
// CHECK-NEXT: plain_try 82 85
// CHECK-NEXT: panicky 81 5
// CHECK-NEXT: ret_value 1 5
// CHECK-NEXT: panic_value -104 9
// CHECK-NEXT: panic_held -102 -101
// CHECK-NEXT: loops 63 0
// CHECK-NEXT: inner 43 44
// CHECK-NEXT: created 52 7
// CHECK-NEXT: coalesced 39 4
// CHECK-NEXT: labeled 123 21
// CHECK-NEXT: generated 923
// CHECK-NEXT: live=0 dbl=0
// IR-LABEL: created(bool c) noexcept {
// IR-NOT: __builtin_create_storage
// IR: return 7;
// IR: __builtin_create_storage<{{.*}}W>()
