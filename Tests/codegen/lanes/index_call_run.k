// A lane of a lane vector indexed by a call, read, assigned, compound
// assigned and stepped, wherever the vector lies. The vector is named as a
// place, then the index runs, then the value: a call that writes the vector
// is seen by the lane operation that follows it.

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s

import std::io::println

type F4 = __builtin_f32x4
type I4 = __builtin_i32x4
type M4 = __builtin_m32x4

struct Holder {
    var v: I4
}

var trace: i32 = 0
var gi:    I4  = [10, 20, 30, 40]
var gf:    F4  = [1.0, 2.0, 3.0, 4.0]
var gm:    M4  = [true, true, false, false]

fn at() -> usize {
    trace = trace * 10 + 1
    return 1
}

fn val(x: i32) -> i32 {
    trace = trace * 10 + 2
    return x
}

fn fval(x: f32) -> f32 {
    return x
}

fn truth() -> bool {
    return true
}

fn refill() -> usize {
    gi = [100, 200, 300, 400]
    return 1
}

fn clobber(x: i32) -> i32 {
    gi = [100, 200, 300, 400]
    return x
}

fn show(v: I4) {
    println(f"{v[0]} {v[1]} {v[2]} {v[3]}")
}

fn globals() {
    var y = gi[at()]
    // CHECK: read 20
    println(f"read {y}")

    trace    = 0
    gi[at()] = val(7)
    // CHECK: order 12 7
    println(f"order {trace} {gi[1]}")

    trace = 0
    gi[at()] += val(5)
    // CHECK: order 12 12
    println(f"order {trace} {gi[1]}")

    gi[at()] -= val(2)
    gi[at()] *= val(3)
    // CHECK: 10 30 30 40
    show(gi)
    gi[at()] /= val(4)
    // CHECK: 10 7 30 40
    show(gi)
    gi[at()] %= val(4)
    // CHECK: 10 3 30 40
    show(gi)
    gi[at()] <<= val(4)
    gi[at()] >>= val(1)
    // CHECK: 10 24 30 40
    show(gi)
    gi[at()] |= val(3)
    gi[at()] &= val(10)
    gi[at()] ^= val(6)
    // CHECK: 10 12 30 40
    show(gi)
    gi[at()]++
    ++gi[at()]
    gi[at()]--
    // CHECK: 10 13 30 40
    show(gi)
    gi[at()] = 9
    gi[at()] /= 2
    // CHECK: 10 4 30 40
    show(gi)

    gf[at()] += fval(1.5)
    gf[at()] *= fval(2.0)
    gf[at()] -= fval(1.0)
    gf[at()] /= fval(4.0)
    // CHECK: float 1.5
    println(f"float {gf[at()]}")

    gm[at()] &= truth()
    gm[at()] ^= truth()
    // CHECK: mask false
    println(f"mask {gm[at()]}")
    gm[at()] |= truth()
    // CHECK: mask true
    println(f"mask {gm[at()]}")
    gm[at()] = !truth()
    // CHECK: mask false
    println(f"mask {gm[at()]}")
}

// The index or the value writes the vector the lane is in.
fn writes() {
    gi = [1, 2, 3, 4]
    var y = gi[refill()]
    // CHECK: index writes 200
    println(f"index writes {y}")

    gi = [1, 2, 3, 4]
    gi[refill()] += val(1)
    // CHECK: 100 201 300 400
    show(gi)

    gi = [1, 2, 3, 4]
    gi[refill()] /= val(2)
    // CHECK: 100 100 300 400
    show(gi)

    gi       = [1, 2, 3, 4]
    gi[at()] = clobber(7)
    // CHECK: 100 7 300 400
    show(gi)

    // the old value of a compound assignment is read before the value runs
    gi = [1, 2, 3, 4]
    gi[at()] += clobber(5)
    // CHECK: 100 7 300 400
    show(gi)

    gi = [10, 20, 30, 40]
    gi[at()] /= clobber(5)
    // CHECK: 100 4 300 400
    show(gi)

    gi = [1, 2, 3, 4]
    gi[at()] |= clobber(5)
    // CHECK: 100 7 300 400
    show(gi)
}

fn places() {
    var local: I4 = [1, 2, 3, 4]
    local[at()] += val(5)
    local[at()] /= val(2)
    // CHECK: local 3
    println(f"local {local[at()]}")

    var h = Holder { v: [1, 2, 3, 4] }
    h.v[at()] = val(8)
    h.v[at()] %= val(5)
    // CHECK: field 3
    println(f"field {h.v[at()]}")

    var arr: [I4; 2] = [[1, 2, 3, 4], [5, 6, 7, 8]]
    arr[1][at()] += val(4)
    arr[at()][at()] /= val(2)
    ++arr[at()][at()]
    // CHECK: element 6 2
    println(f"element {arr[1][at()]} {arr[0][at()]}")

    var        x: I4 = [1, 2, 3, 4]
    var unsafe *p    = unsafe &x
    unsafe {
        (*p)[at()] = val(40)
        (*p)[at()] /= val(4)
        // CHECK: pointer 10 10
        println(f"pointer {(*p)[at()]} {x[1]}")
    }
}

fn main() -> i32 {
    globals()
    writes()
    places()
    return 0
}
