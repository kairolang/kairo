// The result of a write to a lane of a vector or to a bit-field is that place,
// and it is written again: the second write reaches the lane or the field, the
// index runs once and no other lane changes.

ffi "c++" import "write_target.hh"

import std::io::println

type I4 = __builtin_i32x4
type F4 = __builtin_f32x4
type M4 = __builtin_m32x4

class Holder {
    pub var lanes: I4

    fn Holder(self) {
        self.lanes = [1, 2, 3, 4]
    }
}

var gv:    I4  = [1, 2, 3, 4]
var calls: i32 = 0

fn val(x: i32) -> i32 {
    calls += 1
    return x
}

fn at() -> usize {
    calls += 1
    return 2
}

fn show(const what: string, v: I4) {
    println(f"{what} {v[0]} {v[1]} {v[2]} {v[3]}")
}

fn stores() {
    var v: I4 = [1, 2, 3, 4]
    (v[2] = 9) = val(4)
    show("store", v)
    v = [1, 2, 3, 4]
    (v[2] = 9) += val(4)
    show("add", v)
    v           = [1, 2, 3, 4]
    (v[2] += 9) = val(4)
    show("over", v)
    v = [1, 2, 3, 4]
    (v[2] |= 8) |= val(4)
    show("or", v)
    v = [1, 2, 3, 4]
    (v[2] = 9) += 1
    show("add_constant", v)
    v = [1, 2, 3, 4]
    (v[2] = 9) /= 2
    show("divide", v)
    v = [1, 2, 3, 4]
    ((v[2] = 9) += 1) *= val(2)
    show("twice", v)
}

fn steps() {
    var v: I4 = [1, 2, 3, 4]
    ++(v[2] = 9)
    show("pre", v)
    v = [1, 2, 3, 4]
    var a = (v[2] = 9)++
    println(f"post {a} {v[0]} {v[2]}")
    v        = [1, 2, 3, 4]
    (++v[2]) = val(40)
    show("over_pre", v)
    v = [1, 2, 3, 4]
    ++(++v[2])
    show("pre_pre", v)
}

fn values() {
    var v: I4    = [1, 2, 3, 4]
    var q        = ((v[2] = 9) = val(4))
    var i: usize = 1
    var r        = ((v[i] = 9) += 1)
    println(f"values {q} {r} {v[0]} {v[1]} {v[2]}")

    v     = [1, 2, 3, 4]
    calls = 0
    (v[at()] = val(7)) += val(1)
    println(f"index {v[0]} {v[2]} calls {calls}")

    var f: F4 = [1.0, 2.0, 3.0, 4.0]
    (f[2] = 9.0) += 1.0
    var m: M4 = [true, false, false, false]
    (m[2] = false)    = val(1) == 1
    v                 = [1, 2, 3, 4]
    (unsafe v[2] = 9) = val(4)
    println(f"other {f[0]} {f[2]} {m[0]} {m[2]} {v[0]} {v[2]}")
}

fn places() {
    var h           = Holder()
    var a:  [I4; 2] = [[1, 2, 3, 4], [1, 2, 3, 4]]
    var v:  I4      = [1, 2, 3, 4]
    var p:  *I4     = &v
    var xs: [I4]    = [[1, 2, 3, 4]]
    (h.lanes[2] = 9) = val(4)
    show("field", h.lanes)
    (a[1][2] = 9) = val(4)
    show("array", a[1])
    ((*p)[2] = 9) = val(4)
    show("pointer", v)
    (xs[0][2] = 9) = val(4)
    show("element", xs[0])
    (gv[2] = 9) = val(4)
    show("global", gv)
}

fn <T> generic_body(const x: T) {
    var v: I4 = [1, 2, 3, 4]
    (v[2] = 9) = val(4)
    println(f"generic {x} {v[0]} {v[2]}")
}

fn bits() {
    var b: Bits
    b.a       = 2
    (b.a = 9) = val(4)
    var c = b.a
    (b.a = 9) += val(4)
    var d = b.a
    (b.a = 9)++
    var e = b.a
    ++(b.a = 9)
    var f = b.a
    (++b.a) = val(40)
    var g = b.a
    (b.a |= 9) = val(41)
    var h      = b.a
    var y: i32 = 0
    y = (b.a = 9) = val(42)
    println(f"bits {c} {d} {e} {f} {g} {h} {y} {b.a} {b.b}")
}

// The value of the outer write grows the container the lane lies in: the
// place is formed after it.
var rows: [I4] = []

fn grow(x: i32) -> i32 {
    for i in 0..100 {
        rows.push([0, 0, 0, 0])
    }

    return x
}

fn grows() {
    rows.push([1, 2, 3, 4])
    (rows[0][2] = 9) = grow(4)
    println(f"grows {rows[0][0]} {rows[0][2]}")
    (rows[0][2] = 9) += grow(4)
    println(f"grows {rows[0][0]} {rows[0][2]}")
    ++(rows[0][2] = grow(9))
    println(f"grows {rows[0][0]} {rows[0][2]}")
}

// A panic in an operand: what was written before it stays, nothing after it
// runs.
struct Bad {
    var n: i32
}

fn p_at(k: i32) panic -> usize {
    println("at")
    if k == 1 {
        panic Bad { n: k }
    }

    return 2
}

fn p_g(k: i32) panic -> i32 {
    println("g")
    if k == 2 {
        panic Bad { n: k }
    }

    return 9
}

fn p_h(k: i32) panic -> i32 {
    println("h")
    if k == 3 {
        panic Bad { n: k }
    }

    return 4
}

fn panic_store(k: i32) {
    var v: I4 = [1, 2, 3, 4]
    try {
        (v[p_at(k)] = p_g(k)) = p_h(k)
    } catch e: Bad {
        println("caught")
    }

    println(f"{k}: {v[0]} {v[2]}")
}

fn panic_step(k: i32) {
    var v: I4 = [1, 2, 3, 4]
    try {
        (v[p_at(k)] += p_g(k)) *= p_h(k)
    } catch e: Bad {
        println("caught")
    }

    println(f"{k}: {v[0]} {v[2]}")
}

// The same writes at compile time.
eval fn evaluated() -> i32 {
    var v: I4 = [1, 2, 3, 4]
    (v[2] = 9) += 1
    ++(v[1] = 5)
    var q = ((v[3] = 8) |= 1)
    return v[2] * 10 + v[1] + q
}

eval EVALUATED: i32 = evaluated()

fn main() -> i32 {
    stores()
    steps()
    values()
    places()
    generic_body(val(0))
    bits()
    grows()
    for k in 0..4 {
        panic_store(k)
    }

    for k in 0..4 {
        panic_step(k)
    }

    println(f"eval {EVALUATED}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.O0.exe %t.O2.exe
// RUN: %kairo %s -I %S -O0 -o %t.O0.exe 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: %t.O0.exe | %FileCheck %s
// RUN: %kairo %s -I %S -O2 -o %t.O2.exe
// RUN: %t.O2.exe | %FileCheck %s
// QUIET-NOT: warning
// CHECK: store 1 2 4 4
// CHECK-NEXT: add 1 2 13 4
// CHECK-NEXT: over 1 2 4 4
// CHECK-NEXT: or 1 2 15 4
// CHECK-NEXT: add_constant 1 2 10 4
// CHECK-NEXT: divide 1 2 4 4
// CHECK-NEXT: twice 1 2 20 4
// CHECK-NEXT: pre 1 2 10 4
// CHECK-NEXT: post 9 1 10
// CHECK-NEXT: over_pre 1 2 40 4
// CHECK-NEXT: pre_pre 1 2 5 4
// CHECK-NEXT: values 4 10 1 10 4
// CHECK-NEXT: index 1 8 calls 3
// CHECK-NEXT: other 1 10 true true 1 4
// CHECK-NEXT: field 1 2 4 4
// CHECK-NEXT: array 1 2 4 4
// CHECK-NEXT: pointer 1 2 4 4
// CHECK-NEXT: element 1 2 4 4
// CHECK-NEXT: global 1 2 4 4
// CHECK-NEXT: generic 0 1 4
// CHECK-NEXT: bits 4 13 10 10 40 41 42 42 0
// CHECK-NEXT: grows 1 4
// CHECK-NEXT: grows 1 13
// CHECK-NEXT: grows 1 10
// CHECK-NEXT: at
// CHECK-NEXT: g
// CHECK-NEXT: h
// CHECK-NEXT: 0: 1 4
// CHECK-NEXT: at
// CHECK-NEXT: caught
// CHECK-NEXT: 1: 1 3
// CHECK-NEXT: at
// CHECK-NEXT: g
// CHECK-NEXT: caught
// CHECK-NEXT: 2: 1 3
// CHECK-NEXT: at
// CHECK-NEXT: g
// CHECK-NEXT: h
// CHECK-NEXT: caught
// CHECK-NEXT: 3: 1 9
// CHECK-NEXT: at
// CHECK-NEXT: g
// CHECK-NEXT: h
// CHECK-NEXT: 0: 1 48
// CHECK-NEXT: at
// CHECK-NEXT: caught
// CHECK-NEXT: 1: 1 3
// CHECK-NEXT: at
// CHECK-NEXT: g
// CHECK-NEXT: caught
// CHECK-NEXT: 2: 1 3
// CHECK-NEXT: at
// CHECK-NEXT: g
// CHECK-NEXT: h
// CHECK-NEXT: caught
// CHECK-NEXT: 3: 1 12
// CHECK-NEXT: eval 115
