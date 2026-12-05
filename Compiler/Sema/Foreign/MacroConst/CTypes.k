/// --- The Kairo Project ------------- Sema/Foreign/MacroConst/CTypes.k --- ///
///
/// C integer types for the macro-constant evaluator: the target's widths,
/// a type as width, signedness and conversion rank, a value of one, and the
/// promotion and usual-arithmetic-conversion rules between them.
///
///   \detail
///     A type carries its rank because width alone cannot answer the usual
///     arithmetic conversions: `long` and `long long` are both 64 bits on
///     LP64 and `int` and `long` both 32 on LLP64, yet `1UL + 1LL` is
///     `unsigned long long` on the first and `long long` on the second
///     (C11 6.3.1.8). Every width comes from CTarget, which the caller fills
///     from clang's TargetInfo; nothing here assumes one.
///
///     A value is ConstEval's IntConst (sign and 64-bit magnitude), so every
///     value of every type up to 64 bits has one exact form and a result one
///     bit too wide is seen instead of wrapped. A CValue is always inside its
///     type's range: `modulo` is the one way in from outside it.
///
///     Plain `char` is not told apart from `signed char` / `unsigned char`:
///     it is a Char-rank type whose signedness is the target's. Arithmetic
///     cannot see the difference, since it promotes first.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::Node::Declarations::IntConst
import Sema::Check::ConstEval::ConstEval
import std::io

/// C's integer conversion rank (C11 6.3.1.1p1), lowest first. Every
/// standard integer type of one rank has one width; the extended ones
/// (`__int64`, `1i32`) are spellings of these.
pub enum CRank derives u8 {
    Bool = 0,
    Char,
    Short,
    Int,
    Long,
    LongLong,
}

pub struct CIntType {
    pub var bits:      u32   = 0
    pub var is_signed: bool  = false
    pub var rank:      CRank = CRank::Int
}

/// What the evaluator needs of the target and the header's language
/// options. Every width is at most 64 bits.
pub struct CTarget {
    pub var bool_bits:   u32  = 0
    pub var char_bits:   u32  = 0
    pub var short_bits:  u32  = 0
    pub var int_bits:    u32  = 0
    pub var long_bits:   u32  = 0
    pub var llong_bits:  u32  = 0
    pub var char_signed: bool = false
    /// LangOptions::MicrosoftExt: the `i8`..`i64` literal suffixes and the
    /// `__int8`..`__int64` keywords exist.
    pub var ms_ext: bool = false
    /// LangOptions::MSVCCompat: a literal with an `LL` suffix and no `U` is
    /// `long long` even when its top bit is set, as MSVC types it.
    pub var ms_compat: bool = false
}

/// A value of a C integer type, always inside the type's range.
pub struct CValue {
    pub var ty: CIntType
    pub var v:  IntConst
}

/// ConstEval's exact integer kernel. Its arithmetic reads neither the
/// Sema context nor the type table, so a bare instance serves.
priv fn kernel() -> ConstEval {
    return ConstEval()
}

extend CIntType {
    pub fn same(const self, o: CIntType) -> bool {
        return self.bits == o.bits && self.is_signed == o.is_signed && self.rank == o.rank
    }

    /// The largest value, as a magnitude.
    pub fn max_mag(const self) -> u64 {
        var all = (0 as u64) - (1 as u64)
        if self.is_signed {
            return all >> ((65 - self.bits) as u64)
        }

        if self.bits >= 64 {
            return all
        }

        return ((1 as u64) << (self.bits as u64)) - (1 as u64)
    }

    pub fn name(const self) -> string {
        return self.keywords(false)
    }

    /// The type's keywords. `explicit_sign` writes `signed` on a signed
    /// type (`signed long long`), the form the backend spells Kairo's
    /// integers in; without it, the C name a diagnostic quotes (`long long`).
    pub fn keywords(const self, explicit_sign: bool) -> string {
        var s = if (explicit_sign) => ("signed ") else => ("")
        var u = if (self.is_signed) => (s) else => ("unsigned ")
        match self.rank {
            case CRank::Bool {
                return "bool"
            } case CRank::Char {
                return if (self.is_signed) => ("signed char") else => ("unsigned char")
            } case CRank::Short {
                return u + "short"
            } case CRank::Int {
                return u + "int"
            } case CRank::Long {
                return u + "long"
            } default {
                return u + "long long"
            }
        }
    }
}

extend CTarget {
    pub fn bits_of(const self, r: CRank) -> u32 {
        match r {
            case CRank::Bool {
                return self.bool_bits
            } case CRank::Char {
                return self.char_bits
            } case CRank::Short {
                return self.short_bits
            } case CRank::Int {
                return self.int_bits
            } case CRank::Long {
                return self.long_bits
            } default {
                return self.llong_bits
            }
        }
    }

    /// The standard type of rank `r`. `bool` is unsigned whatever is asked.
    pub fn of(const self, r: CRank, is_signed: bool) -> CIntType {
        var t = CIntType{}
        t.rank      = r
        t.bits      = self.bits_of(r)
        t.is_signed = is_signed && r != CRank::Bool
        return t
    }

    pub fn int_type(const self) -> CIntType {
        return self.of(CRank::Int, true)
    }

    pub fn plain_char(const self) -> CIntType {
        return self.of(CRank::Char, self.char_signed)
    }

    /// The lowest-ranked standard type of exactly `bits` (clang's
    /// getIntTypeByWidth, which `1i64` and `__int64` go through: `long`
    /// on LP64, `long long` on LLP64). A type of 0 bits when none is.
    pub fn exact_width(const self, bits: u32, is_signed: bool) -> CIntType {
        var ranks = [CRank::Char, CRank::Short, CRank::Int, CRank::Long, CRank::LongLong]
        for var i: usize = 0; i < ranks.size(); ++i {
            if self.bits_of(ranks[i]) == bits {
                return self.of(ranks[i], is_signed)
            }
        }

        return CIntType{}
    }

    /// Integer promotion (C11 6.3.1.1p2): below int's rank, `int` when it
    /// holds every value of `t`, else `unsigned int`.
    pub fn promote(const self, t: CIntType) -> CIntType {
        if (t.rank as u8) >= (CRank::Int as u8) {
            return t
        }

        if t.bits < self.int_bits || (t.bits == self.int_bits && t.is_signed) {
            return self.int_type()
        }

        return self.of(CRank::Int, false)
    }

    /// The usual arithmetic conversions (C11 6.3.1.8p1) of two promoted
    /// types. Rank decides before width: a signed type wins over an
    /// unsigned one only when it is strictly wider, so `unsigned long` and
    /// `long long` of one width meet at `unsigned long long`.
    pub fn common(const self, a: CIntType, b: CIntType) -> CIntType {
        if a.is_signed == b.is_signed {
            return if ((a.rank as u8) >= (b.rank as u8)) => (a) else => (b)
        }

        var u = if (a.is_signed) => (b) else => (a)
        var s = if (a.is_signed) => (a) else => (b)
        if (u.rank as u8) >= (s.rank as u8) {
            return u
        }

        if s.bits > u.bits {
            return s
        }

        return self.of(s.rank, false)
    }
}

extend CValue {
    /// `v` as a value of `ty`; `v` must already be inside its range.
    pub static fn exact(ty: CIntType, v: IntConst) -> CValue {
        var r = CValue{}
        r.ty = ty
        r.v  = v
        return r
    }

    /// The conversion of an in-range `v` to `ty` (C11 6.3.1.2, 6.3.1.3 as
    /// clang defines the signed case): to `bool`, 0 or 1; else modulo
    /// 2^bits, read back in `ty`'s signedness.
    pub static fn modulo(ty: CIntType, v: IntConst) -> CValue {
        var ce = kernel()
        if ty.rank == CRank::Bool {
            return CValue::exact(
                ty,
                ce.make(
                    false,
                    if (v.mag == (0 as u64)) => (0 as u64) else => (1),
                ),
            )
        }

        return CValue::exact(ty, ce.wrap(v, ty.bits as usize, ty.is_signed))
    }

    /// The value of `ty` whose two's complement low bits are `low`.
    pub static fn of_low(ty: CIntType, low: u64) -> CValue {
        return CValue::modulo(ty, kernel().make(false, low))
    }

    pub static fn zero(ty: CIntType) -> CValue {
        return CValue::exact(ty, kernel().make(false, 0))
    }

    /// The low 64 bits of the two's complement form.
    pub fn low(const self) -> u64 {
        if self.v.neg {
            return (0 as u64) - self.v.mag
        }

        return self.v.mag
    }

    pub fn is_zero(const self) -> bool {
        return self.v.mag == (0 as u64)
    }

    pub fn to(const self, ty: CIntType) -> CValue {
        return CValue::modulo(ty, self.v)
    }

    pub fn str(const self) -> string {
        if self.v.neg {
            return f"-{self.v.mag}"
        }

        return f"{self.v.mag}"
    }
}

/// The two targets the tests run every row on: x86_64 Linux (LP64) and
/// x86_64 Windows (LLP64, clang's MSVC language options).
pub fn test_target_lp64() -> CTarget {
    var t = CTarget{}
    t.bool_bits   = 8
    t.char_bits   = 8
    t.short_bits  = 16
    t.int_bits    = 32
    t.long_bits   = 64
    t.llong_bits  = 64
    t.char_signed = true
    return t
}

pub fn test_target_llp64() -> CTarget {
    var t = test_target_lp64()
    t.long_bits = 32
    t.ms_ext    = true
    t.ms_compat = true
    return t
}

priv fn expect_type(const what: string, got: CIntType, const want: string, bits: u32) -> i32 {
    if got.name() == want && got.bits == bits {
        return 0
    }

    io::println(
        f"CTypes: {what}: got {got.name()} ({got.bits} bits), expected {want} ({bits} bits)",
    )

    return 1
}

/// Promotion and the usual arithmetic conversions where rank and width
/// disagree, on both targets.
pub fn Test() -> i32 {
    var l      = test_target_lp64()
    var w      = test_target_llp64()
    var failed = 0
    failed += expect_type(
        "lp64 long + long long",
        l.common(l.of(CRank::Long, true), l.of(CRank::LongLong, true)),
        "long long",
        64,
    )

    failed += expect_type(
        "lp64 unsigned long + long long",
        l.common(l.of(CRank::Long, false), l.of(CRank::LongLong, true)),
        "unsigned long long",
        64,
    )

    failed += expect_type(
        "llp64 unsigned long + long long",
        w.common(w.of(CRank::Long, false), w.of(CRank::LongLong, true)),
        "long long",
        64,
    )

    failed += expect_type(
        "llp64 long + unsigned int",
        w.common(w.of(CRank::Long, true), w.of(CRank::Int, false)),
        "unsigned long",
        32,
    )

    failed += expect_type(
        "lp64 long + unsigned int",
        l.common(l.of(CRank::Long, true), l.of(CRank::Int, false)),
        "long",
        64,
    )

    failed += expect_type(
        "int + unsigned int",
        l.common(l.int_type(), l.of(CRank::Int, false)),
        "unsigned int",
        32,
    )

    failed += expect_type(
        "promote unsigned short",
        l.promote(l.of(CRank::Short, false)),
        "int",
        32,
    )

    failed += expect_type(
        "promote bool",
        l.promote(l.of(CRank::Bool, false)),
        "int",
        32,
    )

    failed += expect_type(
        "promote unsigned long",
        l.promote(l.of(CRank::Long, false)),
        "unsigned long",
        64,
    )

    failed += expect_type("lp64 exact 64", l.exact_width(64, true), "long", 64)
    failed += expect_type(
        "llp64 exact 64",
        w.exact_width(64, false),
        "unsigned long long",
        64,
    )

    var m = CValue::of_low(l.of(CRank::Char, false), 0x1FF)
    if m.str() != "255" {
        io::println(
            f"CTypes: 0x1FF as unsigned char is {m.str()}, expected 255",
        )

        failed += 1
    }

    var s = CValue::of_low(l.of(CRank::Char, true), 200)
    if s.str() != "-56" {
        io::println(f"CTypes: 200 as signed char is {s.str()}, expected -56")
        failed += 1
    }

    var b = CValue::of_low(l.of(CRank::Bool, false), 0x100)
    if b.str() != "1" {
        io::println(f"CTypes: 0x100 as bool is {b.str()}, expected 1")
        failed += 1
    }

    return failed
}
