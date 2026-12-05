// `x as T?` from an x of type T is the implicit T -> T? written out
// (casting.mdx, Cast Summary): it wraps the value, for a class with
// constructors (none of which is tried as a conversion), a struct with
// none, a plain enum, a safe pointer, and a generic T. A move-only class
// moves into the nullable once, as `var y: M? = m` does.

import std::io

class C {
    pub var v: i32 = 0
    fn C(self, v: i32) { self.v = v }
    fn C(self, s: string) { self.v = -1 }
}

struct P {
    var x: i32
}

enum Color { Red, Green }

class M {
    pub var v: i32 = 0
    fn M(self, v: i32) { self.v = v }
    @move fn M(self, other: Self) {
        self.v  = other.v
        other.v = -1
        io::println(f"move {self.v}")
    }
}

fn <T> wrap(x: T) -> T? {
    return x as T?
}

fn main() -> i32 {
    var c = C(3)
    var oc? = c as C?
    io::println(f"class {unwrap!(oc).v} {c.v}")

    var p = P { x: 4 }
    var op_? = p as P?
    io::println(f"struct {unwrap!(op_).x} {p.x}")

    var e = Color::Green
    var oe? = e as Color?
    io::println(f"enum {(unwrap!(oe)) as u32}")

    var i: i32 = 6
    var *pi = &i
    var *opi? = pi as *i32?
    io::println(f"pointer {*unwrap!(opi)}")

    var w? = wrap(7)
    io::println(f"generic {unwrap!(w)}")
    var wc? = wrap(C(8))
    io::println(f"generic class {unwrap!(wc).v}")

    var m = M(9)
    io::println("built 9")
    var om? = m as M?
    io::println(f"moved {unwrap!(om).v}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: class 3 3
// CHECK-NEXT: struct 4 4
// CHECK-NEXT: enum 1
// CHECK-NEXT: pointer 6
// CHECK-NEXT: generic 7
// CHECK-NEXT: generic class 8
// CHECK-NEXT: built 9
// CHECK-NEXT: move 9
// CHECK-NEXT: moved 9
