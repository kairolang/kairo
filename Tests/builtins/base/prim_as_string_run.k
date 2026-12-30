// Every primitive number, bool, char and string gives one text three ways: `as
// string`, in an f-string and through a `ToString` bound. A float type is
// checked where the target has it.

import std::io

var failed: i32 = 0

fn <T impl ToString> check(const what:    string,
                           const v:       T,
                           const direct:  string,
                           const fstring: string,
                           const want:    string) {
    var bound = v as string
    if direct != want || fstring != want || bound != want {
        failed += 1
        io::println(
            f"{what}: as '{direct}', f-string '{fstring}', bound '{bound}', want '{want}'",
        )
    }
}

fn t_i8() {
    var lo = i8::MIN
    check("i8 min", lo, lo as string, f"{lo}", "-128")
    var hi = i8::MAX
    check("i8 max", hi, hi as string, f"{hi}", "127")
}

fn t_i16() {
    var lo = i16::MIN
    check("i16 min", lo, lo as string, f"{lo}", "-32768")
    var hi = i16::MAX
    check("i16 max", hi, hi as string, f"{hi}", "32767")
}

fn t_i32() {
    var lo = i32::MIN
    check("i32 min", lo, lo as string, f"{lo}", "-2147483648")
    var hi = i32::MAX
    check("i32 max", hi, hi as string, f"{hi}", "2147483647")
}

fn t_i64() {
    var lo = i64::MIN
    check("i64 min", lo, lo as string, f"{lo}", "-9223372036854775808")
    var hi = i64::MAX
    check("i64 max", hi, hi as string, f"{hi}", "9223372036854775807")
}

fn t_i128() {
    var lo = i128::MIN
    check(
        "i128 min",
        lo,
        lo as string,
        f"{lo}",
        "-170141183460469231731687303715884105728",
    )

    var hi = i128::MAX
    check(
        "i128 max",
        hi,
        hi as string,
        f"{hi}",
        "170141183460469231731687303715884105727",
    )
}

fn t_u8() {
    var lo = u8::MIN
    check("u8 min", lo, lo as string, f"{lo}", "0")
    var hi = u8::MAX
    check("u8 max", hi, hi as string, f"{hi}", "255")
}

fn t_u16() {
    var lo = u16::MIN
    check("u16 min", lo, lo as string, f"{lo}", "0")
    var hi = u16::MAX
    check("u16 max", hi, hi as string, f"{hi}", "65535")
}

fn t_u32() {
    var lo = u32::MIN
    check("u32 min", lo, lo as string, f"{lo}", "0")
    var hi = u32::MAX
    check("u32 max", hi, hi as string, f"{hi}", "4294967295")
}

fn t_u64() {
    var lo = u64::MIN
    check("u64 min", lo, lo as string, f"{lo}", "0")
    var hi = u64::MAX
    check("u64 max", hi, hi as string, f"{hi}", "18446744073709551615")
}

fn t_u128() {
    var lo = u128::MIN
    check("u128 min", lo, lo as string, f"{lo}", "0")
    var hi = u128::MAX
    check(
        "u128 max",
        hi,
        hi as string,
        f"{hi}",
        "340282366920938463463374607431768211455",
    )
}

// The target's width picks the limits: the same value as i64 / u64 is the oracle.
fn t_isize() {
    var lo = isize::MIN
    check("isize min", lo, lo as string, f"{lo}", (lo as i64) as string)
    var hi = isize::MAX
    check("isize max", hi, hi as string, f"{hi}", (hi as i64) as string)
}

fn t_usize() {
    var lo = usize::MIN
    check("usize min", lo, lo as string, f"{lo}", (lo as u64) as string)
    var hi = usize::MAX
    check("usize max", hi, hi as string, f"{hi}", (hi as u64) as string)
}

eval if defined!(__FLT16_MAX__) {
    fn t_f16() {
        var hi = f16::MAX
        check("f16 max", hi, hi as string, f"{hi}", "65500")
        var lo = f16::MIN
        check("f16 min", lo, lo as string, f"{lo}", "-65500")
        var tiny = f16::MIN_SUBNORMAL
        check("f16 min subnormal", tiny, tiny as string, f"{tiny}", "6e-08")
        var nz = -0.0f16
        check("f16 -0", nz, nz as string, f"{nz}", "-0")
        var inf = f16::INFINITY
        check("f16 inf", inf, inf as string, f"{inf}", "inf")
        var ninf = f16::NEG_INFINITY
        check("f16 -inf", ninf, ninf as string, f"{ninf}", "-inf")
        var nan = f16::NAN
        check("f16 nan", nan, nan as string, f"{nan}", "nan")
    }
} else {
    fn t_f16() { }
}

eval if defined!(__SSE2__) || defined!(__aarch64__) || defined!(__arm__)
     || defined!(__riscv) || defined!(__loongarch__) || defined!(__wasm__) {
    fn t_bf16() {
        var hi = bf16::MAX
        check("bf16 max", hi, hi as string, f"{hi}", "3.39e+38")
        var lo = bf16::MIN
        check("bf16 min", lo, lo as string, f"{lo}", "-3.39e+38")
        var tiny = bf16::MIN_SUBNORMAL
        check("bf16 min subnormal", tiny, tiny as string, f"{tiny}", "9e-41")
        var nz = -0.0bf16
        check("bf16 -0", nz, nz as string, f"{nz}", "-0")
        var inf = bf16::INFINITY
        check("bf16 inf", inf, inf as string, f"{inf}", "inf")
        var ninf = bf16::NEG_INFINITY
        check("bf16 -inf", ninf, ninf as string, f"{ninf}", "-inf")
        var nan = bf16::NAN
        check("bf16 nan", nan, nan as string, f"{nan}", "nan")
    }
} else {
    fn t_bf16() { }
}

fn t_f32() {
    var hi = f32::MAX
    check("f32 max", hi, hi as string, f"{hi}", "3.4028235e+38")
    var lo = f32::MIN
    check("f32 min", lo, lo as string, f"{lo}", "-3.4028235e+38")
    var tiny = f32::MIN_SUBNORMAL
    check("f32 min subnormal", tiny, tiny as string, f"{tiny}", "1e-45")
    var nz = -0.0f32
    check("f32 -0", nz, nz as string, f"{nz}", "-0")
    var inf = f32::INFINITY
    check("f32 inf", inf, inf as string, f"{inf}", "inf")
    var ninf = f32::NEG_INFINITY
    check("f32 -inf", ninf, ninf as string, f"{ninf}", "-inf")
    var nan = f32::NAN
    check("f32 nan", nan, nan as string, f"{nan}", "nan")
}

fn t_f64() {
    var hi = f64::MAX
    check("f64 max", hi, hi as string, f"{hi}", "1.7976931348623157e+308")
    var lo = f64::MIN
    check("f64 min", lo, lo as string, f"{lo}", "-1.7976931348623157e+308")
    var tiny = f64::MIN_SUBNORMAL
    check("f64 min subnormal", tiny, tiny as string, f"{tiny}", "5e-324")
    var nz = -0.0
    check("f64 -0", nz, nz as string, f"{nz}", "-0")
    var inf = f64::INFINITY
    check("f64 inf", inf, inf as string, f"{inf}", "inf")
    var ninf = f64::NEG_INFINITY
    check("f64 -inf", ninf, ninf as string, f"{ninf}", "-inf")
    var nan = f64::NAN
    check("f64 nan", nan, nan as string, f"{nan}", "nan")
}

eval if (defined!(__x86_64__) || defined!(__i386__)) && !defined!(_MSC_VER) && !defined!(__ANDROID__) && !defined!(__KAIRO_SOFT_FLOAT__) {
    fn t_f80() {
        var hi = f80::MAX
        check(
            "f80 max",
            hi,
            hi as string,
            f"{hi}",
            "1.189731495357231765e+4932",
        )

        var lo = f80::MIN
        check(
            "f80 min",
            lo,
            lo as string,
            f"{lo}",
            "-1.189731495357231765e+4932",
        )

        var tiny = f80::MIN_SUBNORMAL
        check("f80 min subnormal", tiny, tiny as string, f"{tiny}", "4e-4951")
        var nz = -0.0f80
        check("f80 -0", nz, nz as string, f"{nz}", "-0")
        var inf = f80::INFINITY
        check("f80 inf", inf, inf as string, f"{inf}", "inf")
        var ninf = f80::NEG_INFINITY
        check("f80 -inf", ninf, ninf as string, f"{ninf}", "-inf")
        var nan = f80::NAN
        check("f80 nan", nan, nan as string, f"{nan}", "nan")
    }
} else {
    fn t_f80() { }
}

eval if defined!(__SIZEOF_FLOAT128__) || defined!(__wasm__) {
    fn t_f128() {
        var hi = f128::MAX
        check(
            "f128 max",
            hi,
            hi as string,
            f"{hi}",
            "1.189731495357231765085759326628007e+4932",
        )

        var lo = f128::MIN
        check(
            "f128 min",
            lo,
            lo as string,
            f"{lo}",
            "-1.189731495357231765085759326628007e+4932",
        )

        var tiny = f128::MIN_SUBNORMAL
        check("f128 min subnormal", tiny, tiny as string, f"{tiny}", "6e-4966")
        var nz = -0.0f128
        check("f128 -0", nz, nz as string, f"{nz}", "-0")
        var inf = f128::INFINITY
        check("f128 inf", inf, inf as string, f"{inf}", "inf")
        var ninf = f128::NEG_INFINITY
        check("f128 -inf", ninf, ninf as string, f"{ninf}", "-inf")
        var nan = f128::NAN
        check("f128 nan", nan, nan as string, f"{nan}", "nan")
    }
} else {
    fn t_f128() { }
}

fn t_others() {
    var no = false
    check("bool false", no, no as string, f"{no}", "false")
    var yes = true
    check("bool true", yes, yes as string, f"{yes}", "true")
    var nul = '\x00'
    check("char min", nul, nul as string, f"{nul}", "\x00")
    var top = '\U0010FFFF'
    check("char max", top, top as string, f"{top}", "\U0010FFFF")
    var empty: string = ""
    check("string empty", empty, empty, f"{empty}", "")
    var text: string = "a b"
    check("string", text, text, f"{text}", "a b")
}

fn main() -> i32 {
    t_i8()
    t_i16()
    t_i32()
    t_i64()
    t_i128()
    t_u8()
    t_u16()
    t_u32()
    t_u64()
    t_u128()
    t_isize()
    t_usize()
    t_f16()
    t_bf16()
    t_f32()
    t_f64()
    t_f80()
    t_f128()
    t_others()
    io::println(f"prim text: {failed} failed, done")
    return 0
}

// CHECK-NOT: want
// CHECK: prim text: 0 failed, done

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
