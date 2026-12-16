// Generic packs with the element types deduced, never written: zero, one and many
// arguments, a pack beside a leading T, a pack forwarded once and twice, bounded packs,
// and a one-type pack (...xs: T) that reads as a slice.

interface Named { fn name(const self) -> i32 }
struct A { var x: i32 }
struct B { var x: i32 }
extend A impl Named { fn name(const self) -> i32 = 1 }
extend B impl Named { fn name(const self) -> i32 = 2 }

fn <...T> count(...xs: T) -> i32 {
    var n = 0
    for x in xs { n += 1 }
    return n
}
fn <...T> sizes(...xs: T) -> usize {
    var n: usize = 0
    for x in xs { n += sizeof x }
    return n
}
fn <T, ...U> lead(a: T, ...xs: U) -> usize {
    var n: usize = sizeof T * 100
    for x in xs { n += sizeof x }
    return n
}
fn <...T> fwd(...xs: T) -> usize = sizes(xs...)
fn <...T> fwd2(...xs: T) -> usize = fwd(xs...)
fn <...T impl Named> total(...xs: T) -> i32 {
    var n = 0
    for x in xs { n += x.name() }
    return n
}
fn <...T impl Named> fwd_named(...xs: T) -> i32 = total(xs...)
fn <T impl Add> sum_one_type(...xs: T) -> T {
    var t = xs[0]
    for i in 1..xs.size() { t = t + xs[i] }
    return t
}
fn sum_i32(...xs: i32) -> i32 {
    var t = 0
    for i in 0..xs.size() { t += xs[i] }
    return t
}

fn main() -> i32 {
    if count() != 0 || count(1) != 1 || count(1, "a", 2.5, true) != 4 { return 1 }
    if sizes() != 0 || sizes(1i64) != 8 || sizes(1i8, 2i64, 3i16) != 11 { return 2 }
    if lead(1i64) != 800 || lead(1i64, 2i8) != 801 || lead(1i16, 2i8, 3i64) != 209 { return 3 }
    if fwd() != 0 || fwd(1i64, 2i8) != 9 || fwd2(1i64, 2i8, 3i16) != 11 { return 4 }
    if total(A { x: 0 }, B { x: 0 }, A { x: 1 }) != 4 || fwd_named(B { x: 0 }) != 2 || total() != 0 { return 5 }
    if sum_one_type(1, 2, 3) != 6 { return 6 }
    var a: i64 = 4
    if sum_one_type(a, 2, 3) != 9 { return 7 }
    if sum_i32(1, 2, 3) != 6 { return 8 }
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
