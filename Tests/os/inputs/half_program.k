// Shared by the f16 and bf16 run tests (no RUN line). Arithmetic, comparison
// and the conversions with every other number type, on 3000 random encodings
// each, special values and subnormals among them. Each operation's results go
// into one hash, and the expected hashes come from exact rational arithmetic.
// -DNO_BF16 leaves bf16 out, which i686 has only with SSE2 or soft float.
// The text goes out through the target's console, or stdout where there is an
// OS.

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

fn check(const what: string, got: u64, want: u64) {
    if got != want {
        failed += 1
        say(f"{what}: got {got:x}\n")
    }
}

fn mix(h: *u64, v: u64) {
    *h = (*h ^ v) * 0x100000001b3
    *h ^= *h >> 29
}

fn next(s: *u64) -> u64 {
    *s = *s * 6364136223846793005 + 1442695040888963407
    return *s >> 32
}

fn low(s: *u64, bits: u32, finite: bool) -> u128 {
    var n   = next(s)
    var tie = (1 as u128) << (bits - 1)
    if !finite {
        return 0
    }

    if (n & 3) == 0 {
        return tie
    }

    if (n & 3) == 1 {
        return tie - 1
    }

    return if ((n & 3) == 2) => (tie + 1) else => (n >> 2) as u128
}

@no_inline
fn f32_bits(x: f32) -> u64 {
    return if (x != x) => (0x7fc00000 as u64) else => __builtin_bitcast<u32, f32>(x) as u64
}

@no_inline
fn f64_bits(x: f64) -> u64 {
    return if (x != x) => (0x7ff8000000000000 as u64) else => __builtin_bitcast<u64, f64>(x)
}

@no_inline
fn f128_bits(x: f128) -> u128 {
    return if (x != x) => ((0x7fff800000000000 as u128) << 64)
           else => __builtin_bitcast<u128, f128>(x)
}

@no_inline
fn f16_of(b: u16) -> f16 {
    return __builtin_bitcast<f16, u16>(b)
}

@no_inline
fn f16_bits(x: f16) -> u64 {
    return if (x != x) => (0x7e00 as u64) else => __builtin_bitcast<u16, f16>(x) as u64
}

@no_inline
fn f16_arith(h: *[u64], a: f16, b: f16) {
    mix(&(*h)[0], f16_bits(a + b))
    mix(&(*h)[1], f16_bits(a - b))
    mix(&(*h)[2], f16_bits(a * b))
    mix(&(*h)[3], f16_bits(a / b))
    mix(&(*h)[4], f16_bits(-a))
}

@no_inline
fn f16_order(a: f16, b: f16) -> u64 {
    var m: u64 = 0
    if a < b {
        m |= 1
    }

    if a <= b {
        m |= 2
    }

    if a != b {
        m |= 4
    }

    if a > b {
        m |= 8
    }

    if a >= b {
        m |= 16
    }

    if a == b {
        m |= 32
    }

    return m
}

@no_inline
fn f16_wider(h: *[u64], a: f16) {
    mix(&(*h)[6], f32_bits(a as f32))
    mix(&(*h)[7], f64_bits(a as f64))
    var q = f128_bits(a as f128)
    mix(&(*h)[8], (q >> 64) as u64)
    mix(&(*h)[8], q as u64)
    eval if !defined!(NO_BF16) {
        mix(&(*h)[9], bf16_bits(a as bf16))
    }

    mix(&(*h)[10], (a as i32) as i64 as u64)
    mix(&(*h)[10], (a as u32) as u64)
    mix(&(*h)[10], (a as i64) as u64)
    mix(&(*h)[10], a as u64)
}

@no_inline
fn f16_narrow(h: *[u64], a: f32, b: f64, c: f128) {
    mix(&(*h)[11], f16_bits(a as f16))
    mix(&(*h)[12], f16_bits(b as f16))
    mix(&(*h)[13], f16_bits(c as f16))
}

@no_inline
fn f16_ints(h: *[u64], z: u64) {
    mix(&(*h)[14], f16_bits(z as f16))
    mix(&(*h)[14], f16_bits((z as i64) as f16))
    mix(&(*h)[14], f16_bits((z as i32) as f16))
}

fn f16_all() {
    var h: [u64]
    for var i = 0; i < 15; ++i {
        h.push(0xcbf29ce484222325)
    }

    var s: u64 = 1
    for var i = 0; i < 3000; ++i {
        var w  = next(&s)
        var ab = (w & 0xffff) as u16
        var bb = (w >> 16) as u16
        var c  = next(&s)
        if (c & 3) == 0 {
            bb = ab ^ (((c >> 4) & 0x83ff) as u16)
        }

        var a = f16_of(ab)
        f16_arith(&h, a, f16_of(bb))
        mix(&h[5], f16_order(a, f16_of(bb)))
        mix(&h[5], f16_order(a, a))
        f16_wider(&h, a)
        // a wider value on a tie, just under, just over or anywhere between
        var finite = a - a == a - a
        var l0     = low(&s, 13, finite)
        var l1     = low(&s, 42, finite)
        var l2     = low(&s, 102, finite)
        f16_narrow(
            &h,
            __builtin_bitcast<f32, u32>(
                (f32_bits(a as f32) as u32) ^ (l0 as u32),
            ),
            __builtin_bitcast<f64, u64>(f64_bits(a as f64) ^ (l1 as u64)),
            __builtin_bitcast<f128, u128>(f128_bits(a as f128) ^ l2),
        )

        var n = next(&s)
        f16_ints(&h, (n << 32 | next(&s)) >> (n & 63))
    }

    check("f16 add", h[0], 0x94616a85e721ca39)
    check("f16 sub", h[1], 0x4653e00d4053e663)
    check("f16 mul", h[2], 0x57722fd1d73db6b3)
    check("f16 div", h[3], 0xf0e0e58fa9ad459f)
    check("f16 neg", h[4], 0x870558661986f609)
    check("f16 cmp", h[5], 0xfc22d729abb50972)
    check("f16 to_f32", h[6], 0x07ab324ec7f9eeec)
    check("f16 to_f64", h[7], 0xec743c8af73b8ea9)
    check("f16 to_f128", h[8], 0x93f416f5cf51dfb7)
    eval if !defined!(NO_BF16) {
        check("f16 to_other", h[9], 0xd7d35492d7d756ac)
    }

    check("f16 to_int", h[10], 0xc537dcc97679f667)
    check("f16 from_f32", h[11], 0x5ab777b18d5b77a0)
    check("f16 from_f64", h[12], 0xddd73c0244bad74a)
    check("f16 from_f128", h[13], 0x417ca52cdfccc0f1)
    check("f16 from_int", h[14], 0x7878124bd5574a5f)
}

eval if !defined!(NO_BF16) {
    @no_inline
    fn bf16_of(b: u16) -> bf16 {
        return __builtin_bitcast<bf16, u16>(b)
    }

    @no_inline
    fn bf16_bits(x: bf16) -> u64 {
        return if (x != x) => (0x7fc0 as u64) else => __builtin_bitcast<u16, bf16>(x) as u64
    }

    @no_inline
    fn bf16_arith(h: *[u64], a: bf16, b: bf16) {
        mix(&(*h)[0], bf16_bits(a + b))
        mix(&(*h)[1], bf16_bits(a - b))
        mix(&(*h)[2], bf16_bits(a * b))
        mix(&(*h)[3], bf16_bits(a / b))
        mix(&(*h)[4], bf16_bits(-a))
    }

    @no_inline
    fn bf16_order(a: bf16, b: bf16) -> u64 {
        var m: u64 = 0
        if a < b {
            m |= 1
        }

        if a <= b {
            m |= 2
        }

        if a != b {
            m |= 4
        }

        if a > b {
            m |= 8
        }

        if a >= b {
            m |= 16
        }

        if a == b {
            m |= 32
        }

        return m
    }

    @no_inline
    fn bf16_wider(h: *[u64], a: bf16) {
        mix(&(*h)[6], f32_bits(a as f32))
        mix(&(*h)[7], f64_bits(a as f64))
        var q = f128_bits(a as f128)
        mix(&(*h)[8], (q >> 64) as u64)
        mix(&(*h)[8], q as u64)
        mix(&(*h)[9], f16_bits(a as f16))
        mix(&(*h)[10], (a as i32) as i64 as u64)
        mix(&(*h)[10], (a as u32) as u64)
        mix(&(*h)[10], (a as i64) as u64)
        mix(&(*h)[10], a as u64)
    }

    @no_inline
    fn bf16_narrow(h: *[u64], a: f32, b: f64, c: f128) {
        mix(&(*h)[11], bf16_bits(a as bf16))
        mix(&(*h)[12], bf16_bits(b as bf16))
        mix(&(*h)[13], bf16_bits(c as bf16))
    }

    @no_inline
    fn bf16_ints(h: *[u64], z: u64) {
        mix(&(*h)[14], bf16_bits(z as bf16))
        mix(&(*h)[14], bf16_bits((z as i64) as bf16))
        mix(&(*h)[14], bf16_bits((z as i32) as bf16))
    }

    fn bf16_all() {
        var h: [u64]
        for var i = 0; i < 15; ++i {
            h.push(0xcbf29ce484222325)
        }

        var s: u64 = 1
        for var i = 0; i < 3000; ++i {
            var w  = next(&s)
            var ab = (w & 0xffff) as u16
            var bb = (w >> 16) as u16
            var c  = next(&s)
            if (c & 3) == 0 {
                bb = ab ^ (((c >> 4) & 0x83ff) as u16)
            }

            var a = bf16_of(ab)
            bf16_arith(&h, a, bf16_of(bb))
            mix(&h[5], bf16_order(a, bf16_of(bb)))
            mix(&h[5], bf16_order(a, a))
            bf16_wider(&h, a)
            // a wider value on a tie, just under, just over or anywhere between
            var finite = a - a == a - a
            var l0     = low(&s, 16, finite)
            var l1     = low(&s, 45, finite)
            var l2     = low(&s, 105, finite)
            bf16_narrow(
                &h,
                __builtin_bitcast<f32, u32>(
                    (f32_bits(a as f32) as u32) ^ (l0 as u32),
                ),
                __builtin_bitcast<f64, u64>(f64_bits(a as f64) ^ (l1 as u64)),
                __builtin_bitcast<f128, u128>(f128_bits(a as f128) ^ l2),
            )

            var n = next(&s)
            bf16_ints(&h, (n << 32 | next(&s)) >> (n & 63))
        }

        check("bf16 add", h[0], 0xd1d2df2171cb5cee)
        check("bf16 sub", h[1], 0x8aab9612de80c765)
        check("bf16 mul", h[2], 0x101ff8ad8554a096)
        check("bf16 div", h[3], 0xb6361fdf3d707a23)
        check("bf16 neg", h[4], 0x9ab7c5259c8d939b)
        check("bf16 cmp", h[5], 0x9032c79914244eb0)
        check("bf16 to_f32", h[6], 0xafb6a0df1dacd0be)
        check("bf16 to_f64", h[7], 0x11f3786cf3c3a160)
        check("bf16 to_f128", h[8], 0xccc44bbc11038318)
        check("bf16 to_other", h[9], 0x757b70b4c73c14e2)
        check("bf16 to_int", h[10], 0x26410cbcec4d43ff)
        check("bf16 from_f32", h[11], 0x42b29752cd7cdfc9)
        check("bf16 from_f64", h[12], 0x07f7c3b8d72109e3)
        check("bf16 from_f128", h[13], 0x1486065baf0fa087)
        check("bf16 from_int", h[14], 0x71952ccfafb0cdc4)
    }
}

fn main() -> i32 {
    f16_all()
    eval if !defined!(NO_BF16) {
        bf16_all()
    }

    say(f"half: {failed} failed, done\n")
    return failed
}
