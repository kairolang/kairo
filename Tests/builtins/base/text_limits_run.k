// Documented text limits of the softfloat decimal code: a decimal string's first 1000 significant
// digits are exact and anything past them folds into a sticky digit, which is exact whenever no binary
// midpoint sits in the last-digit gap (every case here); fixed-precision output of f256 and f512 gives
// at most 600 significant digits (the digits after the 600th are not written, a larger precision is
// clamped).

import std::io::*

var code: i32 = 0

fn ck(ok: bool, id: i32) {
    if !ok {
        println(f"FAIL {id}")
        if code == 0 {
            code = id
        }
    }
}

fn zeros(n: usize) -> string {
    var s = ""
    for var i: usize = 0; i < n; ++i {
        s.push_string("0")
    }
    return s
}

// The decimal text of m, whose exact expansion is short (a one plus a power of two).
fn exact(m: f512) -> string {
    return f"{m:.400}"
}

// text with its digits padded with zeros to 1000 significant digits, then tail.
fn padded(const text: string, tail: string) -> string {
    var digits = text.size() - 1 // the point
    return text.copy() + zeros(1000 - digits) + tail
}

fn parse64(const s: string) -> f64 {
    return f64::from_string(s) ?? 0.0
}

fn parse32(const s: string) -> f32 {
    return f32::from_string(s) ?? 0.0f32
}

fn parse256(const s: string) -> u256 {
    var r? = F256::from_string(s)
    if r? {
        return r.to_bits()
    }

    return 0
}

fn main() -> i32 {
    // f64: 1 + 2^-53 is the midpoint between 1 and 1 + 2^-52 (ties to even: 1).
    var mid64: f512 = 1.0 + 1.0 / 9007199254740992.0
    var t64 = exact(mid64)
    ck(parse64(t64) == 1.0, 1)
    ck(parse64(padded(t64, "")) == 1.0, 2)
    // One nonzero digit as the 1001st: above the midpoint, so it rounds up.
    ck(parse64(padded(t64, "1")) == 1.0000000000000002220446049250313, 3)
    // A nonzero digit far past the 1001st folds into the same sticky digit.
    ck(parse64(padded(t64, zeros(400) + "1")) == 1.0000000000000002220446049250313, 4)
    // Just below the midpoint: the last digit one lower, nines to the 1001st digit.
    var below = t64.copy()
    below.pop()
    below.push_string("4")
    ck(parse64(padded(below, "")) == 1.0, 5)

    // f32: 1 + 2^-24.
    var mid32: f512 = 1.0 + 1.0 / 16777216.0
    var t32 = exact(mid32)
    ck(parse32(t32) == 1.0f32, 6)
    ck(parse32(padded(t32, "1")) == 1.00000011920928955078125f32, 7)

    // f256: 1 + 2^-237 is the midpoint above 1 at 237 bits of precision.
    var half: f512 = 1.0
    for var i = 0; i < 237; ++i {
        half = half / 2.0
    }
    var t256 = exact(1.0 + half)
    var one = __builtin_bitcast<u256, f256>(1.0)
    var up = __builtin_bitcast<u256, f256>((1.0 + half + half) as f256)
    ck(parse256(t256) == one, 8)
    ck(parse256(padded(t256, "1")) == up, 9)
    ck(parse256(padded(t256, zeros(400) + "1")) == up, 15)

    // Fixed precision: at most 600 significant digits for f256 and f512.
    var x: f256 = 1e-300
    var a = f"{x:.700e}"
    var b = f"{x:.599e}"
    ck(a == b, 10)
    ck(a.size() == 606, 11)
    var y: f512 = 1e-300
    var c = f"{y:.700e}"
    var d = f"{y:.599e}"
    ck(c == d, 12)
    ck(c.size() == 606, 13)
    // Under the limit the digits are all there.
    var e = f"{x:.100e}"
    ck(e.size() == 107, 14)

    println(f"done {code}")
    return code
}

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: done 0
