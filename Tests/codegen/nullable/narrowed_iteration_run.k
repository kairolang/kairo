// A nullable proven non-null is iterated and searched as its value: the
// iterable of a `for` and the right side of `in` read it, as any consumer
// of the value does

import std::io::println

fn text(b: bool) -> string? {
    if b {
        return "abc".copy()
    }

    return null
}

fn list(b: bool) -> [i32]? {
    if b {
        return [1, 2, 3]
    }

    return null
}

fn map() -> {string: i32}? {
    var m: {string: i32} = {}
    m["k".copy()] = 7
    return m
}

fn set() -> {i32}? {
    var s: {i32} = {4}
    return s
}

struct Holder {
    pub var items: [i32]? = null
}

static shared: [i32]? = [5, 6]

fn early() -> i32 {
    var t? = text(true)
    if !t? {
        return 1
    }

    for c in t {
        println(f"c {c}")
    }

    println(f"{'b' in t} {'z' in t} {"bc" in t}")
    return 0
}

fn checked_block() {
    var t? = list(true)
    if t? {
        for x in t {
            println(f"x {x}")
        }

        for *p in t {
            *p += 10
        }

        for x in t {
            println(f"w {x}")
        }

        println(f"{12 in t} {2 in t}")
    }
}

fn containers() {
    var m? = map()
    var s? = set()
    if m? && s? {
        for (k, v) in m {
            println(f"{k} {v}")
        }

        for x in s {
            println(f"s {x}")
        }

        println(f"{"k" in m} {"q" in m} {4 in s} {5 in s}")
    }
}

fn places() {
    var h = Holder { items: [8] }
    if h.items? {
        for x in h.items {
            println(f"f {x}")
        }

        println(f"{8 in h.items}")
    }

    const c? = list(true)
    if c? {
        for x in c {
            println(f"k {x}")
        }

        println(f"{3 in c}")
    }

    var p? = list(true)
    if p? {
        for x in (p) {
            println(f"p {x}")
        }

        println(f"{1 in (p)}")
    }

    // Each check of a global lasts until the next call
    if shared? {
        var found = 6 in shared
        println(f"{found}")
    }
}

// A `??` whose value the loop or `in` needs takes it, so each is used once
fn coalesced_loop() {
    var t?           = list(false)
    var other: [i32] = [30]
    for x in t ?? other {
        println(f"o {x}")
    }
}

fn coalesced_in() {
    var t?           = list(false)
    var other: [i32] = [30]
    println(f"{30 in (t ?? other)}")
}

// A container of nullables takes the left side of `in` as it is
fn left_side() {
    var xs: [i32?] = [1, null]
    var a?         = list(false)
    var n:  i32?   = null
    println(f"{n in xs}")
}

// A pack is no one value: its nullable elements are each iterated
fn sum(...xs: i32?) -> i32 {
    var n = 0
    for x in xs {
        if x? {
            n += x
        }
    }

    return n
}

// A checked const array is read in place, as a const array is
fn const_param(const g: [i32; 3]?) {
    if g? {
        for x in g {
            println(f"a {x}")
        }
    }
}

class Rows {
    pub var items: [i32; 3]? = null

    pub fn show(const self) {
        if self.items? {
            for x in self.items {
                println(f"r {x}")
            }
        }
    }
}

fn const_arrays() {
    const_param([7, 8, 9])
    const c: [i32; 3]? = [4, 5, 6]
    if c? {
        for x in c {
            println(f"l {x}")
        }
    }

    var r = Rows()
    r.items = [1, 2, 3]
    r.show()
}

fn packed() {
    var a: i32? = 1
    var b: i32? = null
    println(f"pack {sum(a, b, a)}")
}

// The local copy a refusal at a loop's head asks for leaves what it copies
// whole: loop over the copy, then read the original again
static advised: [i32]? = [1, 2]

fn advice_global() {
    var c = advised?.copy()
    if c? {
        for x in c {
            println(f"g {x}")
        }
    }
}

class Shelf {
    pub var items: [i32]? = null

    pub fn walk(self) {
        var c = self.items?.copy()
        if c? {
            for x in c {
                println(f"c {x}")
            }
        }

        if self.items? {
            for x in self.items {
                println(f"o {x}")
            }
        }
    }
}

fn advice_array() {
    var g: [i32; 3]? = [7, 8, 9]
    var c            = g
    if c? {
        for x in c {
            println(f"d {x}")
        }
    }

    if g? {
        for x in g {
            println(f"e {x}")
        }
    }
}

fn advice() {
    advice_global()
    advice_global()
    var s = Shelf()
    s.items = [3, 4]
    s.walk()
    advice_array()
}

fn main() -> i32 {
    var r = early()
    checked_block()
    containers()
    places()
    coalesced_loop()
    coalesced_in()
    left_side()
    const_arrays()
    packed()
    advice()
    return r
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: c a
// CHECK-NEXT: c b
// CHECK-NEXT: c c
// CHECK-NEXT: true false true
// CHECK-NEXT: x 1
// CHECK-NEXT: x 2
// CHECK-NEXT: x 3
// CHECK-NEXT: w 11
// CHECK-NEXT: w 12
// CHECK-NEXT: w 13
// CHECK-NEXT: true false
// CHECK-NEXT: k 7
// CHECK-NEXT: s 4
// CHECK-NEXT: true false true false
// CHECK-NEXT: f 8
// CHECK-NEXT: true
// CHECK-NEXT: k 1
// CHECK-NEXT: k 2
// CHECK-NEXT: k 3
// CHECK-NEXT: true
// CHECK-NEXT: p 1
// CHECK-NEXT: p 2
// CHECK-NEXT: p 3
// CHECK-NEXT: true
// CHECK-NEXT: true
// CHECK-NEXT: o 30
// CHECK-NEXT: true
// CHECK-NEXT: true
// CHECK-NEXT: a 7
// CHECK-NEXT: a 8
// CHECK-NEXT: a 9
// CHECK-NEXT: l 4
// CHECK-NEXT: l 5
// CHECK-NEXT: l 6
// CHECK-NEXT: r 1
// CHECK-NEXT: r 2
// CHECK-NEXT: r 3
// CHECK-NEXT: pack 2
// CHECK-NEXT: g 1
// CHECK-NEXT: g 2
// CHECK-NEXT: g 1
// CHECK-NEXT: g 2
// CHECK-NEXT: c 3
// CHECK-NEXT: c 4
// CHECK-NEXT: o 3
// CHECK-NEXT: o 4
// CHECK-NEXT: d 7
// CHECK-NEXT: d 8
// CHECK-NEXT: d 9
// CHECK-NEXT: e 7
// CHECK-NEXT: e 8
// CHECK-NEXT: e 9
// CHECK-NOT: {{.}}
