// f256 and f512 in an eval context at the edges: NaN, the infinities,
// subnormals, overflow and underflow, conversions to and from f16, bf16 and
// f128, and f512 fma. Each eval constant has the bits the same expression
// gives at run time, on operands the optimizer cannot see.

import std::io

eval NAN:  f256 = f256::NAN
eval INF:  f256 = f256::INFINITY
eval NINF: f256 = f256::NEG_INFINITY
eval SUB:  f256 = f256::MIN_SUBNORMAL
eval MINP: f256 = f256::MIN_POSITIVE
eval BIG:  f256 = f256::MAX

// NaN
eval NADD:   f256 = NAN + 1.0
eval NSQRT:  f256 = (-1.0f256).sqrt()
eval NINFS:  f256 = INF - INF
eval NZM:    f256 = INF * 0.0
eval NEQ:    bool = NAN == NAN
eval NIS:    bool = NADD.is_nan() && NSQRT.is_nan() && NINFS.is_nan()
eval NUNORD: bool = NAN.is_unordered(1.0)

// infinities
eval IMUL:   f256 = INF * 2.0
eval INEG:   f256 = -INF
eval IOVF:   f256 = BIG * 2.0
eval IRECIP: f256 = 1.0f256 / INF
eval IMAX:   bool = NINF < BIG && BIG < INF

// subnormals
eval SHALF:   f256 = SUB / 2.0
eval STRIPLE: f256 = SUB * 3.0
eval SFROM:   f256 = MINP / 4.0
eval SBACK:   f256 = SFROM * 4.0
eval SSQRT:   f256 = SFROM.sqrt()
eval SIS:     bool = SFROM.is_subnormal() && !MINP.is_subnormal()

// f16, bf16, f128 <-> f256, f512
eval H:    f16  = 0.1
eval HB:   bf16 = 0.1
eval HQ:   f128 = 0.1
eval H256: f256 = H as f256
eval B256: f256 = HB as f256
eval Q256: f256 = HQ as f256
eval H512: f512 = H as f512
eval B512: f512 = HB as f512
eval Q512: f512 = HQ as f512
eval TH:   f16  = 0.1f256 as f16
eval TB:   bf16 = 0.1f256 as bf16
eval TQ:   f128 = 0.1f256 as f128
eval TH5:  f16  = 0.1f512 as f16
eval TB5:  bf16 = 0.1f512 as bf16
eval TQ5:  f128 = 0.1f512 as f128
eval OVH:  f16  = BIG as f16
eval INFB: bf16 = INF as bf16
eval NANQ: f128 = NAN as f128
eval SUBQ: f128 = SUB as f128
eval HSUB: f256 = f16::MIN_SUBNORMAL as f256

// f512 fma
eval FA:   f512 = 1.0f512 / 3.0
eval FB:   f512 = 3.0
eval FC:   f512 = -1.0
eval FMA:  f512 = FA.fma(FB, FC)
eval FMAI: f512 = f512::INFINITY.fma(0.0, 1.0)

fn r(x: f256) -> f256 {
    return x
}

fn r5(x: f512) -> f512 {
    return x
}

fn r16(x: f16) -> f16 {
    return x
}

fn rb(x: bf16) -> bf16 {
    return x
}

fn rq(x: f128) -> f128 {
    return x
}

fn chk(name: string, ok: bool) {
    if ok {
        io::println(f"{name} ok")
    } else {
        io::println(f"{name} MISMATCH")
    }
}

fn main() -> i32 {
    var nan  = r(f256::NAN)
    var inf  = r(f256::INFINITY)
    var sub  = r(f256::MIN_SUBNORMAL)
    var minp = r(f256::MIN_POSITIVE)
    var big  = r(f256::MAX)
    var one  = r(1.0)

    chk("nan add", NADD.to_bits() == (nan + one).to_bits())
    chk("nan sqrt", NSQRT.to_bits() == (-one).sqrt().to_bits())
    chk("inf - inf", NINFS.to_bits() == (inf - inf).to_bits())
    chk("inf * 0", NZM.to_bits() == (inf * r(0.0)).to_bits())
    chk(
        "nan cmp",
        !NEQ && !(nan == nan) && NIS && NUNORD && nan.is_unordered(one),
    )

    chk("inf mul", IMUL.to_bits() == (inf * r(2.0)).to_bits())
    chk("inf neg", INEG.to_bits() == (-inf).to_bits())
    chk(
        "overflow",
        IOVF.to_bits() == (big * r(2.0)).to_bits() && IOVF.is_infinite(),
    )

    chk("1 / inf", IRECIP.to_bits() == (one / inf).to_bits())
    chk("inf order", IMAX)

    chk("sub half", SHALF.to_bits() == (sub / r(2.0)).to_bits())
    chk("sub triple", STRIPLE.to_bits() == (sub * r(3.0)).to_bits())
    chk("sub from", SFROM.to_bits() == (minp / r(4.0)).to_bits())
    chk("sub back", SBACK.to_bits() == (minp / r(4.0) * r(4.0)).to_bits())
    chk("sub sqrt", SSQRT.to_bits() == (minp / r(4.0)).sqrt().to_bits())
    chk("sub class", SIS && (minp / r(4.0)).is_subnormal())

    var h  = r16(0.1)
    var hb = rb(0.1)
    var hq = rq(0.1)
    var t  = r(0.1)
    var t5 = r5(0.1)
    chk("f16 to f256", H256.to_bits() == (h as f256).to_bits())
    chk("bf16 to f256", B256.to_bits() == (hb as f256).to_bits())
    chk("f128 to f256", Q256.to_bits() == (hq as f256).to_bits())
    chk("f16 to f512", H512.to_bits() == (h as f512).to_bits())
    chk("bf16 to f512", B512.to_bits() == (hb as f512).to_bits())
    chk("f128 to f512", Q512.to_bits() == (hq as f512).to_bits())
    chk("f256 to f16", TH.to_bits() == (t as f16).to_bits())
    chk("f256 to bf16", TB.to_bits() == (t as bf16).to_bits())
    chk("f256 to f128", TQ.to_bits() == (t as f128).to_bits())
    chk("f512 to f16", TH5.to_bits() == (t5 as f16).to_bits())
    chk("f512 to bf16", TB5.to_bits() == (t5 as bf16).to_bits())
    chk("f512 to f128", TQ5.to_bits() == (t5 as f128).to_bits())
    chk("max to f16", OVH.to_bits() == (big as f16).to_bits())
    chk("inf to bf16", INFB.to_bits() == (inf as bf16).to_bits())
    chk("nan to f128", NANQ.to_bits() == (nan as f128).to_bits())
    chk("sub to f128", SUBQ.to_bits() == (sub as f128).to_bits())
    chk(
        "f16 sub to f256",
        HSUB.to_bits() == (r16(f16::MIN_SUBNORMAL) as f256).to_bits(),
    )

    var fa = r5(1.0) / r5(3.0)
    chk("fma512", FMA.to_bits() == fa.fma(r5(3.0), r5(-1.0)).to_bits())
    chk(
        "fma512 inf",
        FMAI.to_bits() == r5(f512::INFINITY).fma(r5(0.0), r5(1.0)).to_bits(),
    )

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --implicit-check-not=MISMATCH
// CHECK: nan add ok
// CHECK: nan sqrt ok
// CHECK: inf - inf ok
// CHECK: inf * 0 ok
// CHECK: nan cmp ok
// CHECK: inf mul ok
// CHECK: inf neg ok
// CHECK: overflow ok
// CHECK: 1 / inf ok
// CHECK: inf order ok
// CHECK: sub half ok
// CHECK: sub triple ok
// CHECK: sub from ok
// CHECK: sub back ok
// CHECK: sub sqrt ok
// CHECK: sub class ok
// CHECK: f16 to f256 ok
// CHECK: bf16 to f256 ok
// CHECK: f128 to f256 ok
// CHECK: f16 to f512 ok
// CHECK: bf16 to f512 ok
// CHECK: f128 to f512 ok
// CHECK: f256 to f16 ok
// CHECK: f256 to bf16 ok
// CHECK: f256 to f128 ok
// CHECK: f512 to f16 ok
// CHECK: f512 to bf16 ok
// CHECK: f512 to f128 ok
// CHECK: max to f16 ok
// CHECK: inf to bf16 ok
// CHECK: nan to f128 ok
// CHECK: sub to f128 ok
// CHECK: f16 sub to f256 ok
// CHECK: fma512 ok
// CHECK: fma512 inf ok
