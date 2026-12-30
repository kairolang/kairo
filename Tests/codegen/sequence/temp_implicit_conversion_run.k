// A temporary that converts to what a parameter takes, by an operator that
// returns a view of it, lives to the end of the statement: the view the
// callee keeps or hands back still reads it.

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

    fn all(const self) -> [const i32;] {
        return self.b
    }
}

class View {
    var p: [const i32;]

    fn View(self, p: [const i32;]) {
        self.p = p
    }
}

class Owner {
    var d: D

    fn Owner(self, n: i32) {
        self.d = D(n)
    }

    @implicit fn op as (const self) -> View {
        return View(self.d.all())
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

fn many(k: i32) -> [D] {
    var v: [D]
    v.push(D(k))
    return v
}

fn first(s: [const D;]) -> [const i32;] {
    return s[0].b
}

fn first_const(const s: [const D;], k: i32) -> [const i32;] {
    return s[0].b
}

fn seen(v: View) -> [const i32;] {
    return v.p
}

fn seen_const(const v: View) -> [const i32;] {
    return v.p
}

fn head(s: [const i32;], k: i32) -> i32 {
    return s[0]
}

fn each(s: [const D;]) -> yield i32 {
    yield s[0].b[0]
    yield s[0].b[1]
}

fn <T> through(const s: T, k: i32) -> i32 {
    return head(first(many(k)), n(2))
}

fn main() -> i32 {
    var x = head(first(many(1)), n(2))
    end("slice of a vector", x)
    x = head(first_const(many(1), n(4)), n(2)) + n(6) / n(1)
    end("slice, beside a block", x)
    x = head(seen(Owner(3)), n(2))
    end("a class's own", x)
    x = head(seen_const(Owner(3)), n(2))
    end("a class's own, const", x)
    x = through<i32>(1, 7)
    end("in a generic", x)
    x = 0
    for v in each(many(5)) {
        x += v
    }

    end("a generator's", x)
    x = head(first(many(1)), 2)
    end("no block", x)
    return 0
}

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK:      slice of a vector: 1 n2 ~1
// CHECK-NEXT: slice, beside a block: 7 n4 n2 n6 n1 ~1
// CHECK-NEXT: a class's own: 3 n2 ~3
// CHECK-NEXT: a class's own, const: 3 n2 ~3
// CHECK-NEXT: in a generic: 7 n2 ~7
// CHECK-NEXT: a generator's: 10 ~5
// CHECK-NEXT: no block: 1 ~1
