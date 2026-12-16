// `unwrap!(x)` in a generic body moves the payload at an instance that cannot
// copy it and copies it at every other: one value is destroyed once, and a
// copied-from nullable still holds its own, also where a pointer to the
// payload is read after the last `unwrap!`.

import std::io

class Tracked {
    pub var id: i32
    pub fn Tracked(self, id: i32) {
        self.id = id
    }

    @move fn Tracked(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }

    fn op finally(self) {
        if self.id != 0 {
            io::println(f"drop {self.id}")
        }
    }
}

class <T> Box {
    pub var v: T?

    pub fn Box(self, v: T) {
        self.v = v
    }

    pub fn take(self) -> T {
        var a = unwrap!(self.v)
        return a
    }
}

fn <T> once(x: T?) -> T {
    var a = unwrap!(x)
    return a
}

fn <T> returned(x: T?) -> T {
    return unwrap!(x)
}

fn <T> read_by_pointer(x: T?) -> (T, T) {
    var *p = &unwrap!(x)
    var a  = unwrap!(x)
    return (a, *p)
}

fn <T> both(x: T?, y: T?) -> (T, T) {
    var a = unwrap!(x)
    var b = unwrap!(y)
    return (a, b)
}

fn <T impl Copyable> twice(x: T?) -> (T, T) {
    var a = unwrap!(x)
    var b = unwrap!(x)
    return (a, b)
}

fn main() -> i32 {
    {
        var t = once<Tracked>(Tracked(1))
        io::println(f"once {t.id}")
    }

    {
        var t = returned<Tracked>(Tracked(2))
        io::println(f"returned {t.id}")
    }

    {
        var b = Box<Tracked>(Tracked(3))
        var t = b.take()
        io::println(f"method {t.id}")
    }

    var n = Box<i32>(4)
    io::println(f"copied {n.take()} {unwrap!(n.v)}")
    var s = both<string>("a", "b")
    io::println(f"both {s.0} {s.1}")
    var p = twice<i32>(5)
    io::println(f"twice {p.0} {p.1}")
    var q = read_by_pointer<i32>(6)
    io::println(f"pointer {q.0} {q.1}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      once 1
// CHECK-NEXT: drop 1
// CHECK-NEXT: returned 2
// CHECK-NEXT: drop 2
// CHECK-NEXT: method 3
// CHECK-NEXT: drop 3
// CHECK-NEXT: copied 4 4
// CHECK-NEXT: both a b
// CHECK-NEXT: twice 5 5
// CHECK-NEXT: pointer 6 6
