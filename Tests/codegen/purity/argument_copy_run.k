// A by-value argument that is a place is copied with its type's copy
// constructor, however the place is written, and the copy is an effect of the
// function that makes the call.

import std::io::println

var copies = 0
class Counted {
    pub var v: i32
    fn Counted(self, v: i32) {
        self.v = v
    }

    @copy fn Counted(self, const o: Self) {
        self.v = o.v
        copies += 1
    }

    fn op + (const self, o: Self) -> i32 {
        o.v += 1
        return self.v + o.v
    }
}

@no_inline
fn take(s: Counted) -> i32 {
    s.v += 1
    return s.v
}

@no_inline
fn pointer(p: *Counted) -> i32 {
    return take(*p)
}

@no_inline
fn name(const p: Counted) -> i32 {
    return take(p)
}

@no_inline
fn choice(const p: Counted, const q: Counted, c: bool) -> i32 {
    return take(if c => p else => q)
}

@no_inline
fn operand(const p: Counted, const q: Counted) -> i32 {
    return p + q
}

fn count(const what: string) {
    println(f"{what} {copies}")
    copies = 0
}

fn main() -> i32 {
    var a = Counted(1)
    copies = 0
    pointer(&a)
    count("pointer")
    name(a)
    count("name")
    choice(a, a, true)
    count("choice")
    operand(a, a)
    count("operand")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK:      pointer 1
// CHECK-NEXT: name 1
// CHECK-NEXT: choice 1
// CHECK-NEXT: operand 1
