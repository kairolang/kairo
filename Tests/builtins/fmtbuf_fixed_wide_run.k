// Fixed notation on f256 and f512 through FmtBuf's spec word: at most 600 significant digits, every one exact and the
// last rounded to even, and zeros in the places past them, so the text is as long as the value.

import builtin::fmt::fmt_buf::FmtBuf
import std::io::println

var code: i32 = 0

fn eq(const got: string, const want: string, const name: string) {
    if !(got == want) {
        println(f"FAIL {name}: got [{got:.80}] want [{want:.80}]")
        code = 1
    }
}

// `prec` -1 is no precision; base 2 is 'f' on a float, base 1 is 'e'
fn spec(prec: i64, base: u64) -> u64 {
    return ((prec + 1) as u64) << 16 | base << 55
}

fn wide(x: f256, sp: u64) -> string {
    var v = F256::from_bits(__builtin_bitcast<u256, f256>(x))
    var b = FmtBuf()
    v.fmt_put_(&b, sp)
    return b.finish()
}

fn wider(x: f512, sp: u64) -> string {
    var v = F512::from_bits(__builtin_bitcast<u512, f512>(x))
    var b = FmtBuf()
    v.fmt_put_(&b, sp)
    return b.finish()
}

// every byte of s from `at` on is '0' or the point
fn zeros_from(const s: string, at: usize) -> bool {
    for var i: usize = at; i < s.size(); ++i {
        var c = s.data()[i]
        if c != ('0' as u8) && c != ('.' as u8) {
            return false
        }
    }

    return true
}

fn main() -> i32 {
    eq(wide(3.0f256, spec(-1, 2)), "3", "whole")
    eq(wide(1e-10f256, spec(-1, 2)), "0.0000000001", "small")
    eq(wide(2.5f256, spec(0, 2)), "2", "tie")
    eq(wide(0.5f256, spec(0, 2)), "0", "tie to zero")
    eq(wide(-1.5f256, spec(0, 2)), "-2", "negative tie")
    eq(wide(9.9996f256, spec(3, 2)), "10.000", "carry")
    eq(wider(0.375f512, spec(2, 2)), "0.38", "f512 tie")
    eq(wider(1e-30f512, spec(2, 2)), "0.00", "far below the last place")

    var big = wide(1e700f256, spec(2, 2))
    // the nearest f256 is just under 10^700
    eq(f"{big.size()}", "703", "1e700 length")
    if !zeros_from(big, 600) {
        println("FAIL 1e700: a digit past the 600th")
        code = 1
    }

    // 2^-1000 has 699 significant digits, from the 302nd place on
    var tiny = wide(0x1p-1000f256, spec(1100, 2))
    var sci  = wide(0x1p-1000f256, spec(599, 1))
    eq(f"{tiny.size()}", "1102", "2^-1000 length")
    eq(f"{tiny:.303}", "0." + "0".repeat(301), "2^-1000 leading zeros")
    // the 600 digits of the 'e' form, in the places 302 to 901
    var digits = FmtBuf()
    for var i: usize = 303; i < 903; ++i {
        digits.put_char(tiny.data()[i] as char, 0)
    }

    var want = FmtBuf()
    want.put_char(sci.data()[0] as char, 0)
    for var i: usize = 2; i < 601; ++i {
        want.put_char(sci.data()[i] as char, 0)
    }

    eq(digits.finish(), want.finish(), "2^-1000 digits")
    if !zeros_from(tiny, 903) {
        println("FAIL 2^-1000: a digit past the 600th")
        code = 1
    }

    var top = F512::max()
    var buf = FmtBuf()
    top.fmt_put_(&buf, spec(0, 2))
    var max = buf.finish()
    println(f"f512 max: {max.size()} digits")
    if code == 0 {
        println("ok")
    }

    return code
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK-NOT: FAIL
// CHECK: f512 max:
// CHECK: ok
