// A by-value parameter of a nullable class type: the function gives the value in
// it a new one, through a reference, a pointer or a closure. The value the call
// passed ends then, also where the operand was bound to a local ahead of the
// call because a later operand is a call.

import std::io::println

var made:  [i32; 16] = [0; 16]
var ended: [i32; 16] = [0; 16]
var last:  i32       = 0

fn mk() -> i32 {
    last += 1
    made[last] += 1
    return last
}

/// An object 0 is none.
fn end(id: i32) {
    if id > 0 {
        ended[id] += 1
    }
}

@no_inline fn two() -> i32 {
    return 2
}

/// Each object made since the last row that did not end once.
fn row(const name: string) {
    var s: string = ""
    for var i: i32 = 1; i <= last; ++i {
        if ended[i] != made[i] {
            s += f" object {i} ended {ended[i]} times"
        }

        made[i]  = 0
        ended[i] = 0
    }

    last = 0
    if s.size() == 0 {
        s = " ok"
    }

    println(f"{name}:{s}")
}

/// Its move is memberwise and leaves the number too, so only its destructor
/// tells what it holds.
class Part {
    pub var id: i32

    fn Part(self, id: i32) {
        self.id = id
    }

    @move fn Part(self, other: Self) = default

    fn op finally(self) {
        end(self.id)
    }

    fn renew(self) {
        var y = Part(mk())
        self = y
    }
}

/// Its own '@move' takes the part, which ends the source's value.
class Holder {
    pub var part: Part

    fn Holder(self, id: i32) {
        self.part = Part(id)
    }

    @move fn Holder(self, other: Self) {
        self.part = other.part
    }
}

fn renew(@inout x: Part?) {
    unwrap!(x).renew()
}

fn renew_part(@inout x: Holder?) {
    unwrap!(x).part.renew()
}

fn direct(p: Part?, n: i32) {
    unwrap!(p).renew()
}

fn by_reference(p: Part?, n: i32) {
    renew(&p)
}

fn by_pointer(p: Part?, n: i32) {
    var *q = &p
    unwrap!(*q).renew()
}

fn by_closure(p: Part?, n: i32) {
    var f = fn ()|*p| {
        unwrap!(*p).renew()
    }

    f()
}

fn by_closure_of_all(p: Part?, n: i32) {
    var f = fn ()|*| {
        unwrap!(*p).renew()
    }

    f()
}

fn of_holder(p: Holder?, n: i32) {
    renew_part(&p)
}

class Taker {
    pub var n: i32

    fn Taker(self, p: Part?, n: i32) {
        renew(&p)
        self.n = n
    }

    fn take(self, p: Part?, n: i32) {
        renew(&p)
        self.n = n
    }
}

fn main() -> i32 {
    direct(Part(mk()), two())
    row("direct")
    by_reference(Part(mk()), two())
    row("by reference")
    by_pointer(Part(mk()), two())
    row("by a pointer")
    by_closure(Part(mk()), two())
    row("by a closure")
    by_closure_of_all(Part(mk()), two())
    row("by a closure of all")
    of_holder(Holder(mk()), two())
    row("of a holder")
    var t = Taker(Part(mk()), two())
    row("constructor")
    t.take(Part(mk()), two())
    row("method")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: direct: ok
// CHECK-NEXT: by reference: ok
// CHECK-NEXT: by a pointer: ok
// CHECK-NEXT: by a closure: ok
// CHECK-NEXT: by a closure of all: ok
// CHECK-NEXT: of a holder: ok
// CHECK-NEXT: constructor: ok
// CHECK-NEXT: method: ok
