// A value handed to a `const` parameter of a nullable type is wrapped on its
// way in. The nullable the parameter refers to lives to the end of the
// statement, so a view the callee hands back still reads it.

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

class Plain {
    var b: [i32; 4]

    fn Plain(self, n: i32) {
        self.b = [n, n, n, n]
    }
}

var out:  string   = ""
var none: [i32; 2] = [40, 2]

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

fn view(const t: D?) -> [const i32;] {
    if t != null {
        return t.b
    }

    return none
}

fn view_two(const t: D?, k: i32) -> [const i32;] {
    if t != null {
        return t.b
    }

    return none
}

fn view_plain(const t: Plain?) -> [const i32;] {
    if t != null {
        return t.b
    }

    return none
}

fn <T> place(const t: T?) -> *const (T?) {
    return &t
}

fn text(const s: string?) -> string {
    if s != null {
        return s[0..]
    }

    return "none"
}

fn made(k: i32) -> string {
    return f"{k}, in a text too long to be kept inside the string itself"
}

fn digit(const s: string, k: i32) -> i32 {
    return s.data()[0] as i32 - 48
}

fn head(s: [const i32;], k: i32) -> i32 {
    return s[0]
}

fn at(p: *const (D?), k: i32) -> i32 {
    return view(*p)[0]
}

fn each(const t: D?) -> yield i32 {
    if t != null {
        yield t.b[0]
        yield t.b[1]
    }
}

class Slot {
    var k: i32

    fn Slot(self, k: i32) {
        self.k = k
    }

    fn of(const self, const t: D?) -> [const i32;] {
        if t != null {
            return t.b
        }

        return none
    }
}

fn main() -> i32 {
    var x = head(view(D(1)), n(2))
    end("view", x)
    x = head(view_two(D(1), n(2)), n(3))
    end("two operands", x)
    x = head(Slot(4).of(D(1)), n(2))
    end("method", x)
    x = head(view_plain(Plain(7)), n(2))
    end("no destructor", x)
    x = at(place<D>(D(1)), n(2))
    end("generic", x)
    x = digit(text(made(5)), n(2))
    end("string", x)

    var kept = made(6)
    x = digit(text(kept), n(2))
    end("a copied string", x)
    x = digit(text("7 is static"), n(2))
    end("a literal", x)
    x = 0
    for v in each(D(1)) {
        x += v
    }

    end("generator", x)
    x = view(D(1))[0]
    end("no block", x)
    return 0
}

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK:      view: 1 n2 ~1
// CHECK-NEXT: two operands: 1 n2 n3 ~1
// CHECK-NEXT: method: 1 n2 ~1
// CHECK-NEXT: no destructor: 7 n2
// CHECK-NEXT: generic: 1 n2 ~1
// CHECK-NEXT: string: 5 n2
// CHECK-NEXT: a copied string: 6 n2
// CHECK-NEXT: a literal: 7 n2
// CHECK-NEXT: generator: 2 ~1
// CHECK-NEXT: no block: 1 ~1
