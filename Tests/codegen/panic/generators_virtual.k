// A `panic` generator as a virtual method, run. Every override returns the
// base's handle, so a call through the base reaches the override's body and
// the error leaves at the step of that handle: from the base itself, from an
// override with a smaller set, and from one that does not panic. A call
// through the derived type makes the same handle.
struct E1 { var code: i32 }
struct E2 { var why: i32 }

class Base {
    fn Base(self) {}
    virtual fn items(self, n: i32) panic(E1, E2) -> yield i32 {
        yield n
        panic E1 { code: 10 }
    }
}

class Narrow derives Base {
    fn Narrow(self) {}
    override fn items(self, n: i32) panic(E2) -> yield i32 {
        yield n * 2
        panic E2 { why: 20 }
    }
}

class Quiet derives Base {
    fn Quiet(self) {}
    override fn items(self, n: i32) -> yield i32 {
        yield n * 3
    }
}

fn total(b: *Base, n: i32) -> i32 {
    var s: i32 = 0
    try {
        for x in b->items(n) { s += x }
    } catch e: E1 { s += e.code } catch e: E2 { s += e.why }
    return s
}

fn main() -> i32 {
    var b = Base()
    var w = Narrow()
    var q = Quiet()
    if total(&b, 1) != 11 { return 1 }
    if total(&w, 1) != 22 { return 2 }
    if total(&q, 1) != 3 { return 3 }

    // through the derived type
    var r: i32 = 0
    try {
        var g = w.items(4)
        r = unwrap!(g.next())
        var h = g.next()
    } catch e: E2 { r += e.why } catch e: E1 { r = -1 }
    if r != 28 { return 4 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
