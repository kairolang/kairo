// A zero-sized value given to a `void` parameter, or cast with `as void`, is
// evaluated for its effects and leaves no unused value behind: the backend
// has nothing to warn about, whatever the operand is.

struct Marker { }

struct <T> Box {
    var inner: T
}

class Tracked {
    fn Tracked(self) { }
    @copy fn Tracked(self, const o: Self) { }
    fn op finally(self) { }
}

var calls: i32 = 0

fn make() -> Marker {
    calls += 1
    return Marker {}
}

fn log(a: void, x: i32) -> i32 {
    return x
}

fn main() -> i32 {
    var r = log(Marker {}, 3)
    var m = Marker {}
    r += log(m, 3)
    r += log(make(), 3)
    var b = Box<Marker> { inner: Marker {} }
    r += log(b, 3)
    r += log(Box<Marker> { inner: Marker {} }, 3)
    var e: [i32; 0]
    r += log(e, 3)
    var t = Tracked()
    r += log(t, 3)
    r += log(Tracked(), 3)
    var f = log
    r += f(m, 3)

    m as void
    make() as void
    Marker {} as void
    b as void
    e as void
    t as void
    Tracked() as void
    var u = m as void
    var w = make() as void
    return r + calls
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.o
// RUN: %kairo %s -c -o %t.o 2>&1 | %FileCheck %s --allow-empty --implicit-check-not=warning --implicit-check-not=error
// RUN: test -s %t.o
