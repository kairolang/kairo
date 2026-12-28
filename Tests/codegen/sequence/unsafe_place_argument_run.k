// A place behind `unsafe`, and an `if` or a `??` of two places, is passed as that
// place in a statement that also formats a string: a C++ function sees the
// object's own address and takes the overload for an lvalue, and so does a Kairo
// `const` parameter. A temporary behind `unsafe` is a temporary still

ffi "c++" import "unsafe_place_argument_run.hh"

import std::io::println

var made:  i32 = 0
var ended: i32 = 0

class Res {
    pub var n: i32
    fn Res(self, n: i32) {
        self.n = n
        made += 1
    }

    @copy fn Res(self, const other: Self) {
        self.n = other.n
        made += 1
    }

    fn op finally(self) {
        ended += 1
        println(f"end {self.n}")
    }
}

class Alone {
    pub var n: i32
    fn Alone(self, n: i32) {
        self.n = n
    }

    @move fn Alone(self, other: Self) {
        self.n  = other.n
        other.n = 0
    }
}

fn alone(const a: Alone) -> i32 {
    return a.n
}

fn lent(const x: D) {
    look(unsafe (&x as unsafe *void))
}

fn <T> lent_any(const x: T) {
    look(unsafe (&x as unsafe *void))
}

fn read(const r: Res) -> i32 {
    return r.n
}

fn main() -> i32 {
    var o = Owner()
    println(f"deref {f(unsafe (*o.ptr()))} {at_d(o)}")
    println(f"string {g(unsafe (*o.text()))} {at_s(o)}")
    println(f"field {f(unsafe o.d)} {at_d(o)}")
    println(f"grouped {f((unsafe (o.d)))} {at_d(o)}")
    println(f"element {f(unsafe o.row[1])} {at_row(o)}")
    println(f"if {f(if (o.n == 0) => (o.d) else => (o.other))} {at_d(o)}")
    println(
        f"unsafe if {f(unsafe (if (o.n == 0) => (*o.ptr()) else => (o.other)))} {at_d(o)}",
    )

    println(f"temporary {f(unsafe D())}")

    lent(unsafe (*o.ptr()))
    println(f"const parameter {at_d(o)}")
    println(f"beside {({ lent(unsafe (*o.ptr())); 1 })} {at_d(o)}")
    println(f"generic {({ lent_any(unsafe (*o.ptr())); 1 })} {at_d(o)}")

    var r           = Res(7)
    var q           = Res(8)
    var held: Res?  = Res(6)
    var row         = [Res(4), Res(3)]
    var i:    usize = 1
    var b           = made
    var e           = ended
    println(f"read {read(unsafe r)} {read(if (o.n == 0) => (r) else => (q))}")
    println(
        f"coalesce {read(held ?? q)} {read(unsafe (held ?? q))} {read(unsafe unwrap!(held))}",
    )

    println(f"element {read(unsafe row[i])} {read(unsafe (row[0]))}")
    println(f"made {made - b}, ended {ended - e}")
    var m = Alone(5)
    println(f"no copy constructor {alone(unsafe m)} {m.n}")
    println(f"made {read(unsafe Res(9))}")
    println(f"one arm made {read(if (o.n == 1) => (r) else => (Res(10)))}")
    println(f"made {made - b}, ended {ended - e}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S -O0 -o %t.exe && %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S -O2 -o %t.exe && %t.exe | %FileCheck %s
// CHECK: deref 1 true
// CHECK-NEXT: string 1 true
// CHECK-NEXT: field 1 true
// CHECK-NEXT: grouped 1 true
// CHECK-NEXT: element 1 true
// CHECK-NEXT: if 1 true
// CHECK-NEXT: unsafe if 1 true
// CHECK-NEXT: temporary 2
// CHECK-NEXT: const parameter true
// CHECK-NEXT: beside 1 true
// CHECK-NEXT: generic 1 true
// CHECK-NEXT: end 6
// CHECK-NEXT: read 7 7
// CHECK-NEXT: coalesce 6 6 6
// CHECK-NEXT: element 3 4
// CHECK-NEXT: made 0, ended 0
// CHECK-NEXT: no copy constructor 5 5
// CHECK-NEXT: made 9
// CHECK-NEXT: end 9
// CHECK-NEXT: one arm made 10
// CHECK-NEXT: end 10
// CHECK-NEXT: made 2, ended 2
// CHECK-NEXT: end {{3|4}}
// CHECK-NEXT: end {{3|4}}
// CHECK-NEXT: end 6
// CHECK-NEXT: end 8
// CHECK-NEXT: end 7
// CHECK-NOT: end
