// RUN: rm -f %t.exe %t3.exe %t4.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --implicit-check-not=MISMATCH
// RUN: %kairo %s -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s --implicit-check-not=MISMATCH
// RUN: %kairo %s -O1 --mcpu=haswell -o %t3.exe
// RUN: if grep -qw avx2 /proc/cpuinfo && grep -qw fma /proc/cpuinfo; then %t3.exe | %FileCheck %s --implicit-check-not=MISMATCH; fi
// RUN: %kairo %s -O2 --mcpu=skylake-avx512 -o %t4.exe
// RUN: if grep -qw avx512f /proc/cpuinfo; then %t4.exe | %FileCheck %s --implicit-check-not=MISMATCH; fi
// REQUIRES: host-x86_64, host-linux, default-sysroot, shell
//
// The exactness rule of eval: every lane operator, `as`, bitcast and
// form evaluated in eval (`eval e`) gives, lane for lane, the bits the
// same operation gives at run time on the same inputs, at the baseline
// level, optimised and where the instructions exist. Each operation stands
// alone, so no contractible shape is compared. The run-time operands come
// through parameters, so nothing is folded first. A NaN lane is compared
// only as a NaN (which NaN is not promised); every other lane bit for bit.

import std::io

type F4 = __builtin_f32x4
type F8 = __builtin_f32x8
type F16 = __builtin_f32x16
type D2 = __builtin_f64x2
type D4 = __builtin_f64x4
type U4 = __builtin_u32x4
type I4 = __builtin_i32x4
type I8 = __builtin_i8x16
type U8 = __builtin_u8x16
type L2 = __builtin_i64x2
type Q2 = __builtin_u64x2
type M4 = __builtin_m32x4

eval A: F4 = [1.5, -0.0, 1.0e30, 3.0]
eval B: F4 = [0.0, 0.0, -1.0e30, 7.0]
eval C: F4 = [3.0, 1.0e-39, -2.5, 1.0e-45]
eval NANBITS: U4 = [0x7FC00000, 0x7F800000, 0xFF800000, 0x7FC00001]
eval NAN: F4 = __builtin_bitcast<F4, U4>(NANBITS)
eval P: F4 = [-0.0, 0.0, 1.0e-39, -1.0]
eval R: F4 = [0.0, -0.0, 1.0, -1.0e-39]
eval DA: D2 = [0.1, 4.9406564584124654e-324]
eval DB: D2 = [10.0, -0.0]
eval DNBITS: Q2 = [0x7FF8000000000000, 0xFFF0000000000000]
eval DN: D2 = __builtin_bitcast<D2, Q2>(DNBITS)
eval BIGI: F4 = [1.0e10, -1.0e10, 2147483520.0, -2147483648.0]
eval ODDI: F4 = [0.9, -0.9, -1.5, 4294967040.0]
eval IV: I4 = [16777217, -16777217, 2147483647, -2147483647 - 1]
eval UV: U4 = [4294967295, 16777217, 33554435, 0]
eval DW: D4 = [1.0e300, 1.0e-320, 0.1, -3.4028235677973366e38]
eval QV: Q2 = [9007199254740993, 18446744073709551615]
eval NEARQ: D2 = [1.8446744073709552e19, -1.0]
eval IA: I4 = [2147483647, -2147483647 - 1, -7, 12]
eval IB: I4 = [1, -1, 3, -5]
eval CNT: I4 = [0, 31, 32, -1]
eval BYTES: I8 = [127, -128, 1, -1, 0, 5, 64, -64, 2, 3, 4, 5, 6, 7, 8, 9]
eval SH8: I8 = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16]
eval TAB: F4 = [1.0, -2.0, 3.0, -4.0]
eval IDX: U4 = [3, 4, 0, 4294967295]
eval M: M4 = [true, false, false, true]
eval WIDE: F16 = [1.0e30, 1.0, -1.0e30, 1.0, 3.0, 1.0e-39, 0.5, 7.0, -2.0, 1.0e20, 1.0, -1.0e20, 0.25, 6.0, 1.0e-30, 2.0]
eval EIGHT: F8 = [0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8]

fn same_f4(name: string, e: F4, r: F4) {
    var be = __builtin_bitcast<U4, F4>(e)
    var br = __builtin_bitcast<U4, F4>(r)
    for var i: usize = 0; i < 4; ++i {
        var en = e[i] != e[i]
        if en != (r[i] != r[i]) || !en && be[i] != br[i] {
            io::println(f"MISMATCH {name} lane {i}: {be[i]:#x} {br[i]:#x}")
            return
        }
    }

    io::println(f"ok {name}")
}

fn same_d2(name: string, e: D2, r: D2) {
    var be = __builtin_bitcast<Q2, D2>(e)
    var br = __builtin_bitcast<Q2, D2>(r)
    for var i: usize = 0; i < 2; ++i {
        var en = e[i] != e[i]
        if en != (r[i] != r[i]) || !en && be[i] != br[i] {
            io::println(f"MISMATCH {name} lane {i}: {be[i]:#x} {br[i]:#x}")
            return
        }
    }

    io::println(f"ok {name}")
}

fn same_d4(name: string, e: D4, r: D4) {
    var be = __builtin_bitcast<__builtin_u64x4, D4>(e)
    var br = __builtin_bitcast<__builtin_u64x4, D4>(r)
    for var i: usize = 0; i < 4; ++i {
        var en = e[i] != e[i]
        if en != (r[i] != r[i]) || !en && be[i] != br[i] {
            io::println(f"MISMATCH {name} lane {i}: {be[i]:#x} {br[i]:#x}")
            return
        }
    }

    io::println(f"ok {name}")
}

fn same_f(name: string, e: f32, r: f32) {
    var en = e != e
    if en != (r != r) || !en && __builtin_bitcast<u32, f32>(e) != __builtin_bitcast<u32, f32>(r) {
        io::println(f"MISMATCH {name}: {e} {r}")
        return
    }

    io::println(f"ok {name}")
}

fn same_u(name: string, e: u64, r: u64) {
    if e != r {
        io::println(f"MISMATCH {name}: {e:#x} {r:#x}")
        return
    }

    io::println(f"ok {name}")
}

fn same_m(name: string, e: M4, r: M4) {
    same_u(name, __builtin_simd_bitmask(e), __builtin_simd_bitmask(r))
}

fn same_i4(name: string, e: I4, r: I4) {
    same_u(name, __builtin_simd_bitmask(e == r), 15)
}

fn floats(a: F4, b: F4, c: F4, nan: F4, p: F4, r: F4, da: D2, db: D2, dn: D2) {
    same_f4("add", eval (A + B), a + b)
    same_f4("add-sub", eval (A + C), a + c)
    same_f4("add-nan", eval (NAN + A), nan + a)
    same_f4("sub", eval (A - C), a - c)
    same_f4("sub-inf", eval (NAN - NAN), nan - nan)
    same_f4("mul", eval (A * C), a * c)
    same_f4("mul-inf", eval (NAN * B), nan * b)
    same_f4("div", eval (A / B), a / b)
    same_f4("div-sub", eval (C / A), c / a)
    same_f4("div-nan", eval (B / NAN), b / nan)
    same_f4("neg", eval (-NAN), -nan)
    same_d2("dadd", eval (DA + DB), da + db)
    same_d2("dmul", eval (DA * DB), da * db)
    same_d2("ddiv", eval (DA / DB), da / db)
    same_d2("dsub-nan", eval (DN - DA), dn - da)
    // CHECK: ok add
    // CHECK: ok dsub-nan
    same_m("eq", eval (A == B), a == b)
    same_m("ne", eval (NAN != NAN), nan != nan)
    same_m("lt", eval (P < R), p < r)
    same_m("le", eval (P <= R), p <= r)
    same_m("gt", eval (NAN > A), nan > a)
    same_m("ge", eval (C >= A), c >= a)
    // CHECK: ok eq
    // CHECK: ok ge
}

fn convs(bigi: F4, oddi: F4, iv: I4, uv: U4, dw: D4, qv: Q2, nearq: D2, nan: F4, a: F4, dn: D2) {
    same_i4("f-i", eval (BIGI as I4), bigi as I4)
    same_i4("f-i-odd", eval (ODDI as I4), oddi as I4)
    same_i4("f-i-nan", eval (NAN as I4), nan as I4)
    same_u("f-u", __builtin_simd_reduce_xor(eval (ODDI as U4) ^ (oddi as U4)), 0)
    same_u("f-u-big", __builtin_simd_bitmask(eval (BIGI as U4) == (bigi as U4)), 15)
    same_f4("i-f", eval (IV as F4), iv as F4)
    same_f4("u-f", eval (UV as F4), uv as F4)
    same_d4("f-d", eval (A as D4), a as D4)
    same_f4("d-f", eval (DW as F4), dw as F4)
    same_d2("q-d", eval (QV as D2), qv as D2)
    same_u("d-q", __builtin_simd_bitmask(eval (NEARQ as Q2) == (nearq as Q2)), 3)
    same_u("d-q-nan", __builtin_simd_bitmask(eval (DN as Q2) == (dn as Q2)), 3)
    same_u("i8-f", __builtin_simd_bitmask(eval (BYTES as __builtin_f32x16) == (BYTES as __builtin_f32x16)), 65535)
    same_f4("bitcast", eval (__builtin_bitcast<F4, U4>(UV)), __builtin_bitcast<F4, U4>(uv))
    // CHECK: ok f-i
    // CHECK: ok bitcast
}

fn forms(a: F4, b: F4, c: F4, nan: F4, p: F4, r: F4, da: D2, db: D2, wide: F16, eight: F8, tab: F4, idx: U4, m: M4) {
    same_f4("min", eval (__builtin_simd_min(P, R)), __builtin_simd_min(p, r))
    same_f4("max", eval (__builtin_simd_max(P, R)), __builtin_simd_max(p, r))
    same_f4("min-nan", eval (__builtin_simd_min(NAN, A)), __builtin_simd_min(nan, a))
    same_f4("max-nan", eval (__builtin_simd_max(A, NAN)), __builtin_simd_max(a, nan))
    same_f4("abs", eval (__builtin_simd_abs(P)), __builtin_simd_abs(p))
    same_f4("sqrt", eval (__builtin_simd_sqrt(C)), __builtin_simd_sqrt(c))
    same_f4("sqrt-nan", eval (__builtin_simd_sqrt(P)), __builtin_simd_sqrt(p))
    same_f4("fma", eval (__builtin_simd_fma(A, C, B)), __builtin_simd_fma(a, c, b))
    same_d2("dfma", eval (__builtin_simd_fma(DA, DB, -DA)), __builtin_simd_fma(da, db, -da))
    same_d2("dsqrt", eval (__builtin_simd_sqrt(DA)), __builtin_simd_sqrt(da))
    same_f("radd", eval (__builtin_simd_reduce_add(WIDE)), __builtin_simd_reduce_add(wide))
    same_f("rmul", eval (__builtin_simd_reduce_mul(EIGHT)), __builtin_simd_reduce_mul(eight))
    same_f("rmin", eval (__builtin_simd_reduce_min(WIDE)), __builtin_simd_reduce_min(wide))
    same_f("rmax", eval (__builtin_simd_reduce_max(EIGHT)), __builtin_simd_reduce_max(eight))
    same_f("radd8", eval (__builtin_simd_reduce_add(EIGHT)), __builtin_simd_reduce_add(eight))
    same_f4("select", eval (__builtin_simd_select(M, NAN, A)), __builtin_simd_select(m, nan, a))
    same_f4("shuffle", eval (__builtin_simd_shuffle<F4>(A, NAN, [7, 0, 5, 2])), __builtin_simd_shuffle<F4>(a, nan, [7, 0, 5, 2]))
    same_f4("lookup", eval (__builtin_simd_lookup(TAB, IDX)), __builtin_simd_lookup(tab, idx))
    same_f4("splat", eval (__builtin_simd_splat<F4>(-0.0)), __builtin_simd_splat<F4>(-0.0))
    // CHECK: ok min
    // CHECK: ok splat
}

fn masks(m: M4) {
    same_u("bits2", eval (__builtin_simd_bitmask(__builtin_simd_splat<__builtin_m64x2>(true))), __builtin_simd_bitmask(__builtin_simd_splat<__builtin_m64x2>(m[0])))
    same_u("bits4", eval (__builtin_simd_bitmask(M)), __builtin_simd_bitmask(m))
    same_u("bits8", eval (__builtin_simd_bitmask(__builtin_simd_splat<__builtin_m16x8>(true))), __builtin_simd_bitmask(__builtin_simd_splat<__builtin_m16x8>(m[0])))
    same_u("bits16", eval (__builtin_simd_bitmask(__builtin_simd_splat<__builtin_m8x16>(true))), __builtin_simd_bitmask(__builtin_simd_splat<__builtin_m8x16>(m[0])))
    same_u("bits32", eval (__builtin_simd_bitmask(__builtin_simd_splat<__builtin_m8x32>(true))), __builtin_simd_bitmask(__builtin_simd_splat<__builtin_m8x32>(m[0])))
    same_u("bits64", eval (__builtin_simd_bitmask(__builtin_simd_splat<__builtin_m8x64>(true))), __builtin_simd_bitmask(__builtin_simd_splat<__builtin_m8x64>(m[0])))
    same_u("any", eval (__builtin_simd_any(M)) as u64, __builtin_simd_any(m) as u64)
    same_u("all", eval (__builtin_simd_all(M)) as u64, __builtin_simd_all(m) as u64)
    // CHECK: ok bits2
    // CHECK: ok all
}

fn ints(ia: I4, ib: I4, cnt: I4, bytes: I8) {
    same_i4("iadd", eval (IA + IB), ia + ib)
    same_i4("isub", eval (IA - IB), ia - ib)
    same_i4("imul", eval (IA * IA), ia * ia)
    same_i4("iand", eval (IA & IB), ia & ib)
    same_i4("ior", eval (IA | IB), ia | ib)
    same_i4("ixor", eval (IA ^ IB), ia ^ ib)
    same_i4("inot", eval (~IA), ~ia)
    same_i4("ineg", eval (-IA), -ia)
    same_i4("ishl", eval (IA << CNT), ia << cnt)
    same_i4("ishr", eval (IA >> CNT), ia >> cnt)
    same_i4("ishs", eval (IA << 5), ia << 5)
    same_i4("imin", eval (__builtin_simd_min(IA, IB)), __builtin_simd_min(ia, ib))
    same_i4("iabs", eval (__builtin_simd_abs(IA)), __builtin_simd_abs(ia))
    same_u("ilt", eval (__builtin_simd_bitmask(IA < IB)), __builtin_simd_bitmask(ia < ib))
    same_u("iradd", eval (__builtin_simd_reduce_add(IA)) as u32, __builtin_simd_reduce_add(ia) as u32)
    same_u("irmax", eval (__builtin_simd_reduce_max(IA)) as u32, __builtin_simd_reduce_max(ia) as u32)
    same_u("b8", __builtin_simd_bitmask(eval ((BYTES + BYTES) << SH8) == ((bytes + bytes) << SH8)), 65535)
    // CHECK: ok iadd
    // CHECK: ok b8
}

fn main() -> i32 {
    floats(A, B, C, NAN, P, R, DA, DB, DN)
    convs(BIGI, ODDI, IV, UV, DW, QV, NEARQ, NAN, A, DN)
    forms(A, B, C, NAN, P, R, DA, DB, WIDE, EIGHT, TAB, IDX, M)
    masks(M)
    ints(IA, IB, CNT, BYTES)
    // CHECK: done
    io::println("done")
    return 0
}
