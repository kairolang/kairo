// A generic function that may panic returns its `const` parameter as one that
// cannot panic does: the value is copied, and the caller's own is left as it
// was. So does a method of a generic class, and a `panic` of the parameter
// copies it into the error. A parameter that is not `const` is still moved,
// which a type that only moves needs. Every object built is ended once
import std::io

struct Bad {
    var n: i32
}

static live:  i32 = 0
static ended: i32 = 0

class Counted {
    pub var id: i32
    pub fn Counted(self, id: i32) {
        self.id = id
        live += 1
    }

    @copy
    pub fn Counted(self, const other: Self) {
        self.id = other.id
        live += 1
    }

    fn op finally(self) {
        live -= 1
        ended += 1
    }
}

fn <T> const_panics(const x: T, bad: bool) panic(Bad) -> T {
    if bad {
        panic Bad { n: 1 }
    }

    return x
}

fn <T> const_plain(const x: T) -> T {
    return x
}

fn <T> value_panics(x: T, bad: bool) panic(Bad) -> T {
    if bad {
        panic Bad { n: 1 }
    }

    return x
}

fn <T> value_plain(x: T) -> T {
    return x
}

fn <T> const_local(x: T) panic(Bad) -> T {
    const y = x
    return y
}

fn <T> raise(const x: T) panic(T) -> i32 {
    panic x
}

class <T> Holder {
    pub fn Holder(self) { }

    pub fn const_panics(const self, const x: T, bad: bool) panic(Bad) -> T {
        if bad {
            panic Bad { n: 1 }
        }

        return x
    }

    pub fn const_plain(const self, const x: T) -> T {
        return x
    }
}

// apart from Holder, whose const methods copy: an instance builds them all
class <T> Mover {
    pub fn Mover(self) { }

    pub fn value_panics(const self, x: T, bad: bool) panic(Bad) -> T {
        if bad {
            panic Bad { n: 1 }
        }

        return x
    }
}

fn narrow() {
    const n: u16 = 300
    const o: u16 = 1
    var   a      = try const_panics(n, false) catch => o
    var   b      = try const_panics(n, true) catch => o
    var   c      = try value_panics(n, false) catch => o
    io::println(f"u16 {a} {b} {c} {const_plain(n)} {value_plain(n)}")

    var h = Holder<u16>()
    var d = try h.const_panics(n, false) catch => o
    var e = try h.const_panics(n, true) catch => o
    var g = try Mover<u16>().value_panics(n, false) catch => o
    io::println(f"u16 method {d} {e} {g} {h.const_plain(n)}")
    io::println(f"u16 local {try const_local(n) catch => o}")
}

fn wide() {
    const n: i128 = 170141183460469231731687303715884105727
    const o: i128 = 1
    var   a       = try const_panics(n, false) catch => o
    var   b       = try value_panics(n, false) catch => o
    var   h       = Holder<i128>()
    var   c       = try h.const_panics(n, false) catch => o
    io::println(f"i128 {a == n} {b == n} {c == n} {const_plain(n) == n}")
}

fn copied() {
    var s = Counted(7)
    var a = try const_panics(s, false) catch => Counted(0)
    var b = try const_panics(s, true) catch => Counted(1)
    var c = const_plain(s)
    var h = Holder<Counted>()
    var d = try h.const_panics(s, false) catch => Counted(0)
    a.id = 8
    io::println(f"class {s.id} {a.id} {b.id} {c.id} {d.id}")
}

fn moved() {
    var a = try value_panics("a text that is too long to be held in place", false) catch => ""
    var h = Mover<string>()
    var b = try h.value_panics("another text that is too long to be held", false) catch => ""
    io::println(f"{a} / {b}")
}

fn raised() {
    try {
        raise(5)
    } catch e: i32 {
        io::println(f"raised {e}")
    }

    var s = Counted(9)
    try {
        raise(s)
    } catch e: Counted {
        io::println(f"raised {e.id} {s.id}")
    }
}

fn main() -> i32 {
    narrow()
    wide()
    copied()
    moved()
    raised()
    io::println(f"live {live} ended {ended > 0}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      u16 300 1 300 300 300
// CHECK-NEXT: u16 method 300 1 300 300
// CHECK-NEXT: u16 local 300
// CHECK-NEXT: i128 true true true true
// CHECK-NEXT: class 7 8 1 7 7
// CHECK-NEXT: a text that is too long to be held in place / another text that is too long to be held
// CHECK-NEXT: raised 5
// CHECK-NEXT: raised 9 9
// CHECK-NEXT: live 0 ended true
