// Shared by the f128 run tests (no RUN line). Arithmetic, comparison and
// conversions of f128, and f16's conversions, on operands the compiler
// cannot fold, each a call of a compiler-rt helper. Expected bits come from
// exact rational arithmetic. The text goes out through the target's console,
// or stdout where there is an OS.

ffi "c" {
    fn sqrtf128(x: f128) -> f128
    fn fmaf128(a: f128, b: f128, c: f128) -> f128
}

eval if defined!(__linux__) {
    import std::io

    fn say(s: string) {
        io::print(s)
    }
} else {
    ffi "c" fn os_rt_say(msg: *const u8, len: usize)

    fn say(s: string) {
        unsafe os_rt_say(s.data(), s.size())
    }
}

var failed: i32 = 0

fn check(const what: string, x: f128, hi: u64, lo: u64) {
    var got  = x.to_bits()
    var want = (hi as u128) << 64 | lo as u128
    if got != want {
        failed += 1
        say(f"{what}: got {got:x}\n")
    }
}

fn truth(const what: string, ok: bool) {
    if !ok {
        failed += 1
        say(f"{what}: wrong\n")
    }
}

@no_inline
fn arithmetic(one: f128, three: f128, seven: f128) {
    var third = one / three
    check("div", third, 0x3ffd555555555555, 0x5555555555555555)
    check("add", third + one, 0x3fff555555555555, 0x5555555555555555)
    check("sub", third - three, 0xc000555555555555, 0x5555555555555555)
    check("mul", third * seven, 0x40002aaaaaaaaaaa, 0xaaaaaaaaaaaaaaaa)
    check("square", third * third, 0x3ffbc71c71c71c71, 0xc71c71c71c71c71c)
    check("negate", -seven / three, 0xc0002aaaaaaaaaaa, 0xaaaaaaaaaaaaaaab)
    check("sqrt", (one + one).sqrt(), 0x3fff6a09e667f3bc, 0xc908b2fb1366ea95)
    check("fma", third.fma(three, -one), 0xbf8d000000000000, 0)
    check(
        "sqrtf128",
        sqrtf128(one + one),
        0x3fff6a09e667f3bc,
        0xc908b2fb1366ea95,
    )

    check("fmaf128", fmaf128(third, three, -one), 0xbf8d000000000000, 0)
}

@no_inline
fn comparison(a: f128, b: f128, nan: f128) {
    truth("<", a < b && !(b < a) && !(a < a))
    truth("<=", a <= b && !(b <= a) && a <= a)
    truth(">", b > a && !(a > b))
    truth(">=", b >= a && !(a >= b))
    truth("==", a == a && !(a == b))
    truth("!=", a != b && !(a != a))
    truth("nan", nan != nan && !(nan == nan) && !(nan < a) && !(nan >= a))
}

@no_inline
fn from_ints(a: i32, b: i64, c: i128, d: u32, e: u64, f: u128) {
    check("i32", a as f128, 0xc01e000000000000, 0)
    check("i64", b as f128, 0xc03dffffffffffff, 0xfffc000000000000)
    check("i128", c as f128, 0xc07dffffffffffff, 0xfffd52ad59cc5384)
    check("u32", d as f128, 0x401efffffffe0000, 0)
    check("u64", e as f128, 0x403effffffffffff, 0xfffe000000000000)
    check("u128", f as f128, 0x407f000000000000, 0)
}

@no_inline
fn to_ints(third: f128, p30: f128, p60: f128, p120: f128) {
    truth("to i32", (-third * p30) as i32 == -357913941)
    truth("to u32", (third * p30) as u32 == 357913941)
    truth("to i64", (-third * p60) as i64 == -384307168202282325)
    truth("to u64", (third * p60) as u64 == 384307168202282325)
    truth(
        "to i128",
        (-third * p120) as i128 == -443075998594971957634602353426781504,
    )

    truth(
        "to u128",
        (third * p120) as u128 == 443075998594971957634602353426781504,
    )
}

@no_inline
fn floats(third: f128, f32v: f32, f64v: f64) {
    check("f32", f32v as f128, 0x3ffb99999a000000, 0)
    check("f64", f64v as f128, 0x3ffb999999999999, 0xa000000000000000)
    truth("to f32", (third as f32).to_bits() == 0x3eaaaaab)
    truth("to f64", (third as f64).to_bits() == 0x3fd5555555555555)
    eval if defined!(WITH_F80) {
        var wide = third as f80
        check("f80", wide as f128, 0x3ffd555555555555, 0x5556000000000000)
    }
}

// x86 has f16 and bf16 only with SSE2 (-DNO_F16 on a build without it)
eval if !defined!(NO_F16) {
    @no_inline
    fn halves(third: f128, f16v: f16, bf16v: bf16, f32v: f32, f64v: f64) {
        truth("f16 to f32", (f16v as f32).to_bits() == 0x3fc00000)
        truth("f32 to f16", (f32v as f16).to_bits() == 0x2e66)
        truth("f64 to f16", (f64v as f16).to_bits() == 0x2e66)
        check("f16", f16v as f128, 0x3fff800000000000, 0)
        check("bf16", (bf16v as f32) as f128, 0x3fff800000000000, 0)
        truth("to f16", (third as f16).to_bits() == 0x3555)
        // clang cannot select f128 to bf16 on aarch64
        eval if !defined!(__aarch64__) {
            truth("to bf16", (third as bf16).to_bits() == 0x3eab)
        }
    }
}

fn main() -> i32 {
    var one   = 1.0f128
    var third = one / 3.0f128
    arithmetic(one, 3.0f128, 7.0f128)
    comparison(one, 3.0f128, (one - one) / (one - one))
    from_ints(
        i32::MIN,
        i64::MIN + 1,
        i128::MIN + 12345678901234567891,
        u32::MAX,
        u64::MAX,
        u128::MAX,
    )

    to_ints(
        third,
        ((1 as i64) << 30) as f128,
        ((1 as i64) << 60) as f128,
        ((1 as i128) << 120) as f128,
    )

    floats(third, 0.1f32, 0.1)
    eval if !defined!(NO_F16) {
        halves(third, 1.5f16, 1.5bf16, 0.1f32, 0.1)
    }

    say(f"f128 {one + third:.10}: {failed} failed, done\n")
    return failed
}
