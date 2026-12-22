// FmtBuf's fixed notation, the spec word built by hand: every digit exact, the last one rounded to even, no
// exponent at any magnitude, and the shortest digits that read back when there is no precision. A whole number has
// no point, as with no spec. Layout of the word: Lib/builtin/fmt/fmt_buf.k.

import builtin::fmt::fmt_buf::FmtBuf
import std::io::println

var CODE: i32 = 0

fn eq(const got: string, const want: string, const name: string) {
    if !(got == want) {
        println(f"FAIL {name}: got [{got}] want [{want}]")
        CODE = 1
    }
}

// `prec` -1 is no precision; base 2 is 'f' on a float; flags: 1 '+', 4 '0'; align: 1 <, 2 >, 3 ^
fn spec(prec: i64, width: u64, align: u64, flags: u64) -> u64 {
    var base: u64 = 2
    return width | (((prec + 1) as u64) << 16) | (align << 53) | (base << 55) | (flags << 57)
}

fn d(v: f64, sp: u64) -> string {
    var b = FmtBuf()
    b.put_f64(v, sp)
    return b.finish()
}

fn s(v: f32, sp: u64) -> string {
    var b = FmtBuf()
    b.put_f32(v, sp)
    return b.finish()
}

fn shortest() {
    var f = spec(-1, 0, 0, 0)
    eq(d(3.5, f), "3.5", "3.5")
    eq(d(3.0, f), "3", "whole")
    eq(d(100.0, f), "100", "hundred")
    eq(d(0.00000004, f), "0.00000004", "small")
    eq(d(1e23, f), "100000000000000000000000", "1e23")
    eq(d(-0.0, f), "-0", "-0.0")
    eq(d(0.1, f), "0.1", "0.1")
    eq(s(0.1f32, f), "0.1", "0.1f32")
    eq(s(1e20f32, f), "100000000000000000000", "1e20f32")
}

fn places() {
    eq(d(3.5, spec(3, 0, 0, 0)), "3.500", ".3")
    eq(d(0.5, spec(0, 0, 0, 0)), "0", "tie 0.5")
    eq(d(1.5, spec(0, 0, 0, 0)), "2", "tie 1.5")
    eq(d(2.5, spec(0, 0, 0, 0)), "2", "tie 2.5")
    eq(d(0.125, spec(2, 0, 0, 0)), "0.12", "tie 0.125")
    eq(d(0.375, spec(2, 0, 0, 0)), "0.38", "tie 0.375")
    eq(d(2.675, spec(2, 0, 0, 0)), "2.67", "2.675 is below the half")
    eq(d(9.9996, spec(3, 0, 0, 0)), "10.000", "carry into a new digit")
    eq(d(9.5, spec(0, 0, 0, 0)), "10", "carry, no point")
    eq(d(0.0006, spec(3, 0, 0, 0)), "0.001", "up into the last place")
    eq(d(0.0005, spec(3, 0, 0, 0)), "0.001", "0.0005 is above the half")
    eq(d(0.0004, spec(3, 0, 0, 0)), "0.000", "down to zero")
    eq(d(1e-300, spec(3, 0, 0, 0)), "0.000", "far below")
    eq(d(-0.0, spec(2, 0, 0, 0)), "-0.00", "-0.0 .2")
    eq(
        d(-0.001, spec(1, 0, 0, 0)),
        "-0.0",
        "a negative that rounds to zero keeps its sign",
    )

    eq(d(0.0, spec(4, 0, 0, 0)), "0.0000", "zero")
    eq(d(1234567.891, spec(1, 0, 0, 0)), "1234567.9", "millions")
    eq(s(16777216.0f32, spec(2, 0, 0, 0)), "16777216.00", "f32")
}

fn layout() {
    var zero: f64 = 0.0
    var inf       = 1.0 / zero
    eq(d(3.5, spec(2, 8, 0, 0)), "    3.50", "width")
    eq(d(3.5, spec(2, 8, 1, 0)), "3.50    ", "left")
    eq(d(3.5, spec(2, 8, 3, 0)), "  3.50  ", "center")
    eq(d(-3.5, spec(2, 8, 0, 4)), "-0003.50", "zero pad")
    eq(d(3.5, spec(2, 8, 0, 5)), "+0003.50", "plus, zero pad")
    eq(d(inf, spec(2, 6, 0, 4)), "   inf", "inf")
    eq(d(-inf, spec(-1, 0, 0, 0)), "-inf", "-inf")
}

// the text of a large magnitude is as long as its value, well past the buffer's inline room
fn long_texts() {
    var big = d(1e300, spec(0, 0, 0, 0))
    eq(f"{big.size()}", "301", "1e300 length")
    eq(f"{big:.32}", "10000000000000000525047602552044", "1e300 digits")
    var max = d(1.7976931348623157e308, spec(2, 0, 0, 0))
    eq(f"{max.size()}", "312", "f64 max length")
    var tiny = d(4.9e-324, spec(-1, 0, 0, 0))
    eq(f"{tiny.size()}", "326", "f64 min subnormal length")
    var wide = d(1e300, spec(-1, 400, 0, 0))
    eq(f"{wide.size()}", "400", "width around a long value")
    var deep = d(0.1, spec(100, 0, 0, 0))
    eq(
        deep,
        "0.1000000000000000055511151231257827021181583404541015625000000000000000000000000000000000000000000000",
        "0.1 .100",
    )
}

fn narrow_and_wide() {
    var f = spec(-1, 0, 0, 0)
    var b = FmtBuf()
    b.put_f16(65504.0f16, spec(1, 0, 0, 0))
    b.put_f16(0.1f16, f)
    b.put_bf16(256.0bf16, spec(0, 0, 0, 0))
    F8E4M3(448.0).fmt_put_(&b, spec(2, 0, 0, 0))
    F8E5M2(57344.0).fmt_put_(&b, f)
    // 6e4 reads back as the one f8e5m2 value 57344
    eq(b.finish(), "65504.00.1256448.0060000", "f16, bf16, f8")

    eval if defined!(__x86_64__) && !defined!(_MSC_VER) {
        var x = FmtBuf()
        x.put_f80(1e4000f80, spec(0, 0, 0, 0))
        // the nearest f80 is just under 10^4000
        eq(f"{x.finish().size()}", "4000", "f80 1e4000")
        x.put_f80(1e-4000f80, f)
        eq(f"{x.finish().size()}", "4002", "f80 1e-4000")
    }

    eval if defined!(__SIZEOF_FLOAT128__) {
        var q = FmtBuf()
        q.put_f128(1e4900f128, spec(3, 0, 0, 0))
        eq(
            f"{q.finish().size()}",
            "4904",
            "f128 1e4900, the nearest is just under",
        )

        q.put_f128(2.5f128, spec(0, 0, 0, 0))
        eq(q.finish(), "2", "f128 tie")
    }
}

fn main() -> i32 {
    shortest()
    places()
    layout()
    long_texts()
    narrow_and_wide()
    if CODE == 0 {
        println("ok")
    }

    return CODE
}

// --- lit wiring ---
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.o2.exe
// RUN: %t.o2.exe | %FileCheck %s
// CHECK-NOT: FAIL
// CHECK: ok
