// Views that hold nothing a temporary owns past its statement: one read
// within the statement, one of a local, of a view or of a literal, a copy,
// and one of a string that may be a view itself, which a call returned.
// Strings allocated and dropped after each line reuse a block it freed, so a
// stale view would print their text.

import std::io

class Buf {
    pub var v: [i32]

    fn Buf(self, n: i32) {
        self.v = [n, n + 1, n + 2]
    }

    fn all(const self) -> [const i32;] {
        return self.v[0..2]
    }
}

class Names {
    pub var all: [string]

    fn has(self, const s: string) -> bool {
        return s in self.all
    }

    fn add(self, s: string) {
        s.push('.')
        self.all.push(s)
    }

    fn add_through(self, s: string) {
        var t: string = ""
        t = s
        t.push('.')
        self.all.push(t)
    }
}

fn mk(n: i32) -> string {
    return f" item {n} long enough to be on the heap "
}

fn word(const s: string) -> string {
    return s.trim()[0..4]
}

fn same(s: string) -> string {
    return s
}

fn part(c: bool, const s: string) -> string {
    if c {
        return s[1..5]
    }

    return s.copy() + "!"
}

fn literal() -> string {
    return " literal "
}

fn again(n: i32) -> string {
    if n > 0 {
        return again(n - 1)
    }

    return "end"
}

fn nums() -> [i32] {
    return [1, 2, 3]
}

fn sum(xs: [const i32;]) -> i32 {
    var out = 0
    for x in xs {
        out += x
    }

    return out
}

fn show(const s: string) {
    var kept: [string]
    for var i: usize = 0; i < 64; ++i {
        kept.push("ZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZ".copy() + "Z")
    }

    std::io::println(s)
}

fn headers() {
    if mk(5).trim() == mk(5)[1..mk(5).size() - 1] {
        std::io::println("if")
    }

    match mk(6)[1..5] {
        case "item" {
            std::io::println("match")
        } default {
            std::io::println("other")
        }
    }

    for x in nums()[1..] {
        std::io::println(f"{x}")
    }
}

fn main() -> i32 {
    show(mk(1).trim())
    var n = mk(1).trim().size() + mk(2)[1..].size()
    std::io::println(f"{n}")
    var s = mk(3)
    var a = s.trim()
    var b = a[0..4]
    show(b)
    var c = "  literal  ".trim()
    show(c)
    var d = mk(4).trim().copy()
    show(d)
    var e = mk(4)[1..] + "!"
    show(e)
    var f = word(s)[1..]
    show(f)
    var g = same(s[1..7]).trim()
    show(g)
    var h = part(true, s)[1..]
    show(h)
    var i = literal().trim()
    show(i)
    var j = again(2)[1..]
    show(j)
    var names = Names()
    names.add(mk(7).trim())
    show(names.all[0])
    names.add_through(mk(8).trim())
    show(names.all[1])
    std::io::println(f"{names.has(mk(7).trim())}")
    var   buf = Buf(7)
    const k   = buf.all()
    const l   = buf.v[1..]
    std::io::println(
        f"{sum(k)} {sum(l)} {sum(Buf(1).all())} {sum(nums()[1..])}",
    )

    var m = nums()[1..].to_vec()
    std::io::println(f"{m[0]}")
    headers()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: exec
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --strict-whitespace --match-full-lines
// CHECK:item 1 long enough to be on the heap
// CHECK-NEXT:73
// CHECK-NEXT:item
// CHECK-NEXT:literal
// CHECK-NEXT:item 4 long enough to be on the heap
// CHECK-NEXT:item 4 long enough to be on the heap !
// CHECK-NEXT:tem
// CHECK-NEXT:item 3
// CHECK-NEXT:tem
// CHECK-NEXT:literal
// CHECK-NEXT:nd
// CHECK-NEXT:item 7 long enough to be on the heap.
// CHECK-NEXT:item 8 long enough to be on the heap.
// CHECK-NEXT:false
// CHECK-NEXT:15 17 3 5
// CHECK-NEXT:2
// CHECK-NEXT:if
// CHECK-NEXT:match
// CHECK-NEXT:2
// CHECK-NEXT:3
