// A `const self` extension method is called on a `@fieldwidth` field: the call
// reads the field into a temporary and passes that, so the method sees the
// field's value at its width and the field itself is untouched. The method is
// written for a plain, a generic (written and inferred) and a `bool` or plain
// enum receiver, on fields of several widths.

import std::io::println

enum Mode { Off, Low, High }

struct Bits {
    @fieldwidth(3)  var a:     u32
    @fieldwidth(11) var b:     u16
    @fieldwidth(1)  var on:    bool = false
    @fieldwidth(2)  var mode:  Mode
    @fieldwidth(7)  var s:     i8
    var                 plain: u32
}

extend u32 {
    fn next(const self) -> u32 {
        return self + 1
    }

    fn <U> tag(const self, const o: U) -> i32 {
        return (self as i32) * 10
    }
}

extend u16 {
    fn doubled(const self) -> u16 {
        return self * 2
    }
}

extend i8 {
    fn negated(const self) -> i32 {
        return -(self as i32)
    }
}

extend bool {
    fn flipped(const self) -> bool {
        return !self
    }
}

extend Mode {
    fn rank(const self) -> i32 {
        if self == Mode::High {
            return 2
        }

        if self == Mode::Low {
            return 1
        }

        return 0
    }
}

struct Outer { var b: Bits }

fn at(p: *Bits) -> u32 {
    return p->a.next()
}

fn main() -> i32 {
    var b = Bits()
    b.a     = 5
    b.b     = 1500
    b.on    = true
    b.mode  = Mode::High
    b.s     = -3
    b.plain = 40
    println(f"{b.a.next()} {(b.a).next()} {b.a.next().next()}")
    println(f"{b.b.doubled()} {b.on.flipped()} {b.mode.rank()} {b.s.negated()}")
    println(f"{b.a.tag<bool>(true)} {b.a.tag(2.5)} {b.a.tag(3)}")
    println(f"{b.plain.next()}")
    var o = Outer()
    o.b.a = 7
    println(f"{o.b.a.next()} {at(&b)}")
    var *p = &o.b
    println(f"{p->a.next()} {p->a}")
    // the stores truncate to the width, and the call sees what was stored
    b.a = 9
    println(f"{b.a} {b.a.next()}")
    println(f"{b.a} {b.b} {b.on} {b.mode as i32} {b.s} {b.plain}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, !host-windows
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 6 6 7
// CHECK-NEXT: 3000 false 2 3
// CHECK-NEXT: 50 50 50
// CHECK-NEXT: 41
// CHECK-NEXT: 8 6
// CHECK-NEXT: 8 7
// CHECK-NEXT: 1 2
// CHECK-NEXT: 1 1500 true 2 -3 40
