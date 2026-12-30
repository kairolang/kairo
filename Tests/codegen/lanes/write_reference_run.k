// A write to a lane of a vector, passed where a reference binds it, passes the
// lane's new value: a lane has no address. A C++ `const T&` and `T&&`
// parameter and a generic `const` one see what the lane holds after the write.

ffi "c++" import "write_reference.hh"

import std::io::println

type I4 = __builtin_i32x4
type F4 = __builtin_f32x4

class Holder {
    pub var lanes: I4

    fn Holder(self) {
        self.lanes = [1, 2, 3, 4]
    }
}

fn val(x: i32) -> i32 {
    return x
}

fn <T> held(const x: T) -> T {
    return x
}

fn <T> generic_body(const x: T) {
    var v: I4 = [1, 2, 3, 4]
    println(
        f"generic {x} {take_cref(v[1] |= 8)} {take_generic(v[2] = 9)} {v[0]} {v[1]} {v[2]}",
    )
}

fn vector() {
    var v: I4 = [1, 2, 3, 4]
    var a     = take_cref(v[1] |= 1)
    var b     = take_cref(v[1] = 9)
    var c     = take_cref(v[1] &= 5)
    var d     = take_cref(v[1] ^= val(3))
    var e     = take_cref(v[1] = val(9))
    var f     = take_cref((v[1] |= 2))
    println(f"vector {a} {b} {c} {d} {e} {f} {v[0]} {v[1]}")

    v = [1, 2, 3, 4]
    var g = take_cref(v[1] += 1)
    var h = take_cref(++v[1])
    var i = take_cref(v[1]++)
    var j = take_cref(v[1] /= 2)
    println(f"steps {g} {h} {i} {j} {v[0]} {v[1]}")

    v = [1, 2, 3, 4]
    var k = take_generic(v[1] |= 1)
    var l = take_forward(v[2] = 9)
    var m = take_value(v[3] |= 8)
    var n = held(v[1] = 7)
    println(f"other {k} {l} {m} {n} {v[0]}")

    v = [1, 2, 3, 4]
    var box = Box(v[2] = 7)
    var s   = Sink()
    println(
        f"callee {box.v} {s.take(v[1] = 9)} {take_two(v[1], v[2] |= 8)} {v[0]}",
    )
}

fn floats() {
    var f: F4 = [1.0, 2.0, 3.0, 4.0]
    var a     = take_float(f[1] = 9.0)
    var b     = take_float(f[1] += 1.0)
    println(f"float {a} {b} {f[0]} {f[1]}")
}

fn places() {
    var h           = Holder()
    var a:  [I4; 2] = [[1, 2, 3, 4], [1, 2, 3, 4]]
    var v:  I4      = [1, 2, 3, 4]
    var p:  *I4     = &v
    var xs: [I4]    = [[1, 2, 3, 4]]
    println(
        f"places {take_cref(h.lanes[1] = 9)} {take_cref(a[1][1] |= 9)} {take_cref((*p)[1] = 9)} {take_cref(xs[0][1] = 9)}",
    )

    println(f"untouched {h.lanes[0]} {a[1][0]} {v[0]} {xs[0][0]}")
}

// A write whose value nothing reads is no cast, and warns about nothing.
fn dropped() {
    var v: I4 = [0, 0, 0, 0]
    (v[1] = 9)
    (v[1] += 1)
    for var i: i32 = 0; i < 3; v[0] |= 1 {
        i += 1
    }

    for var i: i32 = 0; i < 3; (v[2] = 5) {
        i += 1
    }

    println(f"dropped {v[0]} {v[1]} {v[2]}")
}

// Nor is one whose value a grouping drops: the arms of an `if`, a `match`
// arm, a grouped `unsafe`, on a lane or a bit-field.
struct Narrow {
    @fieldwidth(8) var f: i32
    @fieldwidth(8) var g: i32
}

fn grouped(c: i32) {
    var v: I4 = [1, 2, 3, 4]
    if (c == 0) => (v[1] = 9) else => (v[1] = 8)
    if (c == 1) => (v[2] += 1) else if (c == 0) => (v[2] |= 8) else => (v[2] ^= 1)
    if (c == 0) => (if (c == 1) => (v[3] = 5) else => (v[3]++)) else => (v[3] = 6)
    unsafe (v[0] = 7)
    unsafe (if (c == 0) => (v[0] += 1) else => (v[0] = 0))
    match c {
        case 0 => (v[0] += 1)
        default => (v[0] = 0)
    }

    for var i: i32 = 0; i < 1; if (c == 0) => (v[1] += 1) else => (v[1] = 0) {
        i += 1
    }

    var n = Narrow { f: 1, g: 2 }
    if (c == 0) => (n.f = 9) else => (n.f = 8)
    unsafe (n.g |= 4)
    println(f"grouped {v[0]} {v[1]} {v[2]} {v[3]} {n.f} {n.g}")
}

fn main() -> i32 {
    dropped()
    grouped(val(0))
    vector()
    floats()
    places()
    generic_body(val(0))
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.O0.exe %t.O2.exe
// RUN: %kairo %s -I %S -O0 -o %t.O0.exe 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: %t.O0.exe | %FileCheck %s
// RUN: %kairo %s -I %S -O2 -o %t.O2.exe
// RUN: %t.O2.exe | %FileCheck %s
// QUIET-NOT: warning
// CHECK: dropped 1 10 5
// CHECK-NEXT: grouped 9 10 11 5 9 6
// CHECK-NEXT: vector 3 9 1 2 9 11 1 11
// CHECK-NEXT: steps 3 4 4 2 1 2
// CHECK-NEXT: other 3 9 12 7 1
// CHECK-NEXT: callee 7 9 105 1
// CHECK-NEXT: float 9 10 1 10
// CHECK-NEXT: places 9 11 9 9
// CHECK-NEXT: untouched 1 1 1 1
// CHECK-NEXT: generic 0 10 9 1 10 9
