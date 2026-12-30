// A temporary handed to a `fn` value, or to an object's `op ()`, lives to the
// end of the statement, as one handed to a function by name does. So does an
// object whose `op ()` is called.

import std::io::println

class D {
    var n: i32
    var b: [i32; 4]

    fn D(self, n: i32) {
        self.n = n
        self.b = [n, n, n, n]
    }

    @move fn D(self, other: Self) {
        self.n  = other.n
        self.b  = other.b
        other.n = -other.n
    }

    fn op finally(self) {
        if self.n > 0 {
            say(f"~{self.n}")
        }

        self.b[0] = -100
    }
}

class Views {
    var d: D

    fn Views(self, n: i32) {
        self.d = D(n)
    }

    fn op () (const self, const other: D) -> [const i32;] {
        return other.b
    }

    fn op () (const self, k: i32) -> [const i32;] {
        return self.d.b
    }
}

var out: string = ""

fn say(const s: string) {
    out.push_string(s)
    out.push_string(" ")
}

fn n(x: i32) -> i32 {
    say(f"n{x}")
    return x
}

fn end(const tag: string, v: i32) {
    println(f"{tag}: {v} {out}")
    out.clear()
}

fn view(const d: D) -> [const i32;] {
    return d.b
}

fn head(s: [const i32;], k: i32) -> i32 {
    return s[0]
}

fn through(f: fn(D) -> [const i32;]) -> i32 {
    return head(f(D(2)), n(2))
}

class Keeps {
    var f: fn(D) -> [const i32;]

    fn Keeps(self) {
        self.f = view
    }
}

fn first(const d: D, const e: D) -> [const i32;] {
    return d.b
}

fn given(@move d: D) -> [const i32;] {
    return d.b
}

fn counted(@inout k: i32, const d: D) -> [const i32;] {
    k += 1
    return d.b
}

fn main() -> i32 {
    var f = view
    var x = head(f(D(1)), n(2))
    end("fn value", x)
    x = through(view)
    end("parameter", x)
    x = through(fn (const d: D) -> [const i32;] { return d.b })
    end("closure", x)

    var k = Keeps()
    x = head(k.f(D(1)), n(2))
    end("field", x)

    var v = Views(7)
    x = head(v(D(1)), n(2))
    end("op ()", x)
    x = head(Views(3)(1), n(2))
    end("a temporary's op ()", x)
    x = f(D(1))[0]
    end("no block", x)

    var g = first
    x = head(g(D(1), D(2)), n(3))
    end("first of two", x)

    var h: fn(@move D) -> [const i32;] = given
    x = head(h(D(1)), n(2))
    end("a moved one", x)

    var p    = counted
    var many = 0
    x = head(p(&many, D(1)), n(2)) + many
    end("beside a place", x)

    x = 0
    for v in g(D(4), D(5))[0..2] {
        x += v
        say("in")
    }

    end("for", x)

    for v in (if n(1) == 1 => (g(D(4), D(5))) else => (g(D(6), D(7))))[0..2] {
        say(f"v{v}")
    }

    end("arm", 0)

    var list: [i32; 2] = [head(g(D(1), D(2)), n(3)), n(4)]
    end("declaration", list[0])
    return 0
}

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK:      fn value: 1 n2 ~1
// CHECK-NEXT: parameter: 2 n2 ~2
// CHECK-NEXT: closure: 2 n2 ~2
// CHECK-NEXT: field: 1 n2 ~1
// CHECK-NEXT: op (): 1 n2 ~1
// CHECK-NEXT: a temporary's op (): 3 n2 ~3
// CHECK-NEXT: no block: 1 ~1
// CHECK-NEXT: first of two: 1 n3 ~2 ~1
// CHECK-NEXT: a moved one: 1 n2 ~1
// CHECK-NEXT: beside a place: 2 n2 ~1
// CHECK-NEXT: for: 8 in in ~5 ~4
// CHECK-NEXT: arm: 0 n1 v4 v4 ~5 ~4
// CHECK-NEXT: declaration: 1 n3 n4 ~2 ~1
