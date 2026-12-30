// A number written behind the expansion of a pack (`f(xs..., z)`) is converted
// to the type of the parameter it reaches, whatever number of elements the
// pack has: none, one or more. A parameter with a default leaves that to the
// instance, and the number arrives there unchanged too

import std::io::println

fn narrow(a: i64, k: u8, b: i64) -> i64 {
    return a * 100000 + (k as i64) * 10000 + b
}

fn sign(a: i32, k: u8, b: i64) -> i64 {
    return b
}

fn real(a: i32, k: i32, b: f64) -> f64 {
    return b
}

fn whole(a: f64, k: f64, b: u8) -> u8 {
    return b
}

fn ends(a: i64, k: u8, b: i64, c: i64) -> i64 {
    return a * 100000 + (k as i64) * 10000 + b + c
}

fn defaulted(a: i64, k: u8, b: i64, c: i64 = 4) -> i64 {
    return a * 100000 + (k as i64) * 10000 + b + c
}

fn brief(a: i64, b: i64, c: i64 = 3) -> i64 {
    return a * 100 + b * 10 + c
}

fn <...Y> tail(a: i64, k: u8, ...r: Y) {
    println(f"{a} {k}")
    eval for x in r {
        println(f"{x}")
    }
}

fn marked(a: i64, on: bool, b: i64, c: i64 = 4) -> i64 {
    return a * 100 + b + c
}

fn half(a: i64, h: f16, b: f64, c: i64 = 4) -> f64 {
    return b
}

fn <...Y> after_mark(a: i64, on: bool, ...r: Y) {
    eval for x in r {
        println(f"{x}")
    }
}

fn <...Y> after_letter(a: i64, h: char, ...r: Y) {
    eval for x in r {
        println(f"{x}")
    }
}

fn <...Y> after_number(a: i64, n: i64, ...r: Y) {
    eval for x in r {
        println(f"{x}")
    }
}

class V {
    var q: i64
    fn V(self) {
        self.q = 1
    }

    fn m(const self, a: i64, k: u8, b: i64) -> i64 {
        return self.q * 1000000 + narrow(a, k, b)
    }
}

class P {
    pub var s: i64
    fn P(self, a: i64, k: u8, b: i64) {
        self.s = narrow(a, k, b)
    }
}

fn <...X> last(...xs: X) -> i64 {
    var z: i64 = 1000
    return narrow(xs..., z)
}

fn <...X> both(...xs: X) -> i64 {
    var z: i64 = 1000
    return narrow(z, xs..., z)
}

fn <...X> last_two(...xs: X) -> i64 {
    var z: i64 = 1000
    return ends(xs..., z, 500)
}

fn <...X> none_given(...xs: X) -> i64 {
    var a: i64 = 1
    var k: u8  = 7
    var z: i64 = 1000
    return narrow(xs..., a, k, z)
}

fn <...X> twice(...xs: X) -> i64 {
    var z: i64 = 1000
    return narrow(xs..., xs..., z)
}

fn <...X> negative(...xs: X) -> i64 {
    var z: i64 = -5
    return sign(xs..., z)
}

fn <...X> fraction(...xs: X) -> f64 {
    return real(xs..., 2.75)
}

fn <...X> cut(...xs: X) -> u8 {
    var z: u8 = 200
    return whole(xs..., z)
}

fn <...X> method(...xs: X) -> i64 {
    var z: i64 = 1000
    var v      = V()
    return v.m(xs..., z)
}

fn <...X> qualified(...xs: X) -> i64 {
    var z: i64 = 1000
    var v      = V()
    return V::m(v, xs..., z)
}

fn <...X> built(...xs: X) -> i64 {
    var z: i64 = 1000
    var p      = P(xs..., z)
    return p.s
}

fn <...X> with_default(...xs: X) -> i64 {
    var z: i64 = 1000
    return defaulted(xs..., z)
}

fn <...X> with_brief(...xs: X) -> i64 {
    var z: i64 = 7
    return brief(xs..., z)
}

fn <...X> into_pack(...xs: X) {
    var z: i64 = 1000
    tail(xs..., z)
}

fn <...X> past_bool(...xs: X) -> i64 {
    var z: i64 = 77
    return marked(xs..., z)
}

fn <...X> past_half(...xs: X) -> f64 {
    var z: f64 = 1000.123
    return half(xs..., z)
}

fn <...X> bool_and_pack(...xs: X) {
    var z: i64 = 77
    after_mark(xs..., z)
    after_mark(xs..., 0.5)
}

fn <...X> letter_and_pack(...xs: X) {
    var z: i64 = 1234567
    after_letter(xs..., z)
}

fn <...X> number_and_pack(...xs: X) {
    var z = true
    after_number(xs..., z)
}

fn main() -> i32 {
    // CHECK: 171000
    println(f"{last(1 as i64, 7 as u8)}")
    // CHECK-NEXT: 100071000
    println(f"{both(7 as u8)}")
    // CHECK-NEXT: 171500
    println(f"{last_two(1 as i64, 7 as u8)}")
    // CHECK-NEXT: -5
    println(f"{negative(1, 7 as u8)}")
    // CHECK-NEXT: 2.75
    println(f"{fraction(1, 7)}")
    // CHECK-NEXT: 200
    println(f"{cut(1.5, 2.5)}")
    // CHECK-NEXT: 1171000
    println(f"{method(1 as i64, 7 as u8)}")
    // CHECK-NEXT: 1171000
    println(f"{qualified(1 as i64, 7 as u8)}")
    // CHECK-NEXT: 171000
    println(f"{built(1 as i64, 7 as u8)}")
    // CHECK-NEXT: 171000
    println(f"{none_given()}")
    // CHECK-NEXT: 771000
    println(f"{twice(7 as u8)}")
    // CHECK-NEXT: 171004
    println(f"{with_default(1 as i64, 7 as u8)}")
    // CHECK-NEXT: 173
    println(f"{with_brief(1 as i64)}")
    // CHECK-NEXT: 127
    println(f"{with_brief(1 as i64, 2 as i64)}")
    // CHECK-NEXT: 1 7
    // CHECK-NEXT: 1000
    into_pack(1 as i64, 7 as u8)
    // CHECK-NEXT: 181
    println(f"{past_bool(1 as i64, true)}")
    // CHECK-NEXT: 1000.123
    println(f"{past_half(1 as i64, 2 as f16)}")
    // CHECK-NEXT: 77
    // CHECK-NEXT: 0.5
    bool_and_pack(1 as i64, true)
    // CHECK-NEXT: 1234567
    letter_and_pack(1 as i64, 'a')
    // CHECK-NEXT: true
    number_and_pack(1 as i64, 2 as i64)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
