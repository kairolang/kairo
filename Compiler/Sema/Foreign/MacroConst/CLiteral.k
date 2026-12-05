/// --- The Kairo Project ----------- Sema/Foreign/MacroConst/CLiteral.k --- ///
///
/// C integer and character literals: a pp-number or a character constant's
/// spelling to its value and C type on a given target.
///
///   \detail
///     An integer literal takes the first type in its row that holds the
///     value (C11 6.4.4.1p5):
///
///       suffix   decimal               hex, octal or binary
///       none     int, long, llong      int, uint, long, ulong, llong, ullong
///       U        uint, ulong, ullong   same
///       L        long, llong           long, ulong, llong, ullong
///       UL       ulong, ullong         same
///       LL       llong                 llong, ullong
///       ULL      ullong                same
///
///     Suffix letters take either case and either order, but the two Ls of
///     LL are one case (`1lL` is no literal). Binary takes the hex column,
///     as clang does. A `'` digit separator sits between two digits.
///     Nothing fits: not importable, which is stricter than clang, whose
///     unsuffixed decimal past `long long` warns and becomes unsigned.
///
///     With Microsoft extensions, `i8` `i16` `i32` `i64` and their `ui`
///     forms name an exact type, as clang's ActOnNumericLiteral picks it:
///     `i8` is plain `char`, `ui8` `unsigned char`, any other the
///     lowest-ranked type of that width (`1i64` is `long long` on LLP64).
///     The value must fit the width unsigned and is read back in the type,
///     so `200i8` is -56. With MSVC compatibility an `LL` literal is
///     `long long` even when its top bit is set.
///
///     A character constant is an `int` whose value is the character read
///     as a plain `char`, so `'\xFF'` is -1 where char is signed. Prefixed
///     (`L'x'`), multi-character and non-ASCII constants are not imported.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import Lexer::ImmBig::Int128
import Lexer::Immediate::Immediate
import Sema::Foreign::MacroConst::CTypes::{
    CIntType,
    CRank,
    CTarget,
    CValue,
    test_target_llp64,
    test_target_lp64,
}
import Sema::Foreign::MacroConst::Outcome::{
    CEvalResult,
    MacroFailReason,
}
import Support::Ascii::{
    is_digit,
    is_hex_digit,
}
import std::io

/// An integer suffix, decoded.
struct IntSuffix {
    var ok:          bool = false
    var is_unsigned: bool = false
    var longs:       u8   = 0     ///< 1 for L, 2 for LL
    var ms_bits:     u32  = 0     ///< the width of an `iN` / `uiN` suffix, 0 for none
}

priv fn is_u(c: u8) -> bool {
    return c == ('u' as u8) || c == ('U' as u8)
}

priv fn is_l(c: u8) -> bool {
    return c == ('l' as u8) || c == ('L' as u8)
}

/// `[uU]?[iI](8|16|32|64)` when Microsoft extensions are on; the width,
/// or 0 when `s` is no such suffix.
priv fn ms_suffix_bits(const s: string, @inout is_unsigned: bool) -> u32 {
    var i: usize = 0
    if s.size() > 0 && is_u(s.data()[0]) {
        i = 1
    }

    if i >= s.size() || (s.data()[i] != ('i' as u8) && s.data()[i] != ('I' as u8)) {
        return 0
    }

    var bits: u32 = 0
    for var k = i + 1; k < s.size(); ++k {
        if !is_digit(s.data()[k]) || bits > 64 {
            return 0
        }

        bits = bits * 10 + ((s.data()[k] - ('0' as u8)) as u32)
    }

    if bits != 8 && bits != 16 && bits != 32 && bits != 64 {
        return 0
    }

    is_unsigned = i == 1
    return bits
}

priv fn parse_suffix(const s: string, t: CTarget) -> IntSuffix {
    var r = IntSuffix{}
    if t.ms_ext {
        var u    = false
        var bits = ms_suffix_bits(s, &u)
        if bits != 0 {
            r.ok          = true
            r.is_unsigned = u
            r.ms_bits     = bits
            return r
        }
    }

    var i: usize = 0
    while i < s.size() {
        var c = s.data()[i]
        if is_u(c) && !r.is_unsigned {
            r.is_unsigned = true
            i += 1
        } else if is_l(c) && r.longs == 0 {
            // clang takes LL only as two of one case: `lL` is no suffix.
            if i + 1 < s.size() && s.data()[i + 1] == c {
                r.longs = 2
                i += 2
            } else {
                r.longs = 1
                i += 1
            }
        } else {
            return r
        }
    }

    r.ok = true
    return r
}

/// The literal with `digits` (no prefix, no separators) in `radix` and
/// `suffix`, typed by its row of the table above.
pub fn type_integer(const digits: string,
                    radix:        u8,
                    const suffix: string,
                    t:            CTarget) -> CEvalResult {
    var sfx = parse_suffix(suffix, t)
    if !sfx.ok {
        return CEvalResult::bad(
            MacroFailReason::BadLiteral,
            f"suffix '{suffix}'",
        )
    }

    if digits.size() == 0 {
        return CEvalResult::bad(MacroFailReason::BadLiteral, "no digits")
    }

    var lo: u64 = 0
    var hi: u64 = 0
    for var i: usize = 0; i < digits.size(); ++i {
        var d = Immediate::get_digit_value(digits.data()[i], radix)
        if d == 0xFF {
            return CEvalResult::bad(
                MacroFailReason::BadLiteral,
                f"digit '{digits}' in base {radix}",
            )
        }

        if Int128::mul_add_64(&lo, radix, d, &hi) {
            return CEvalResult::bad(MacroFailReason::LiteralTooLarge, digits)
        }
    }

    if sfx.ms_bits != 0 {
        var ty = if (sfx.ms_bits == 8 && !sfx.is_unsigned) => (t.plain_char())
                 else => (t.exact_width(sfx.ms_bits, !sfx.is_unsigned))
        if ty.bits == 0 {
            return CEvalResult::bad(
                MacroFailReason::BadLiteral,
                f"no {sfx.ms_bits}-bit type for suffix '{suffix}'",
            )
        }

        if (sfx.ms_bits < 64) && (lo >> (sfx.ms_bits as u64)) != (0 as u64) {
            return CEvalResult::bad(MacroFailReason::LiteralTooLarge, digits)
        }

        return CEvalResult::good(CValue::of_low(ty, lo))
    }

    var ranks          = [CRank::Int, CRank::Long, CRank::LongLong]
    var allow_unsigned = sfx.is_unsigned || radix != 10
    for var k = sfx.longs as usize; k < ranks.size(); ++k {
        if !sfx.is_unsigned {
            var s = t.of(ranks[k], true)
            if lo <= s.max_mag() {
                return CEvalResult::good(CValue::of_low(s, lo))
            }

            if t.ms_compat && sfx.longs == 2 {
                return CEvalResult::good(CValue::of_low(s, lo))
            }
        }

        if allow_unsigned {
            var u = t.of(ranks[k], false)
            if lo <= u.max_mag() {
                return CEvalResult::good(CValue::of_low(u, lo))
            }
        }
    }

    return CEvalResult::bad(MacroFailReason::LiteralTooLarge, digits)
}

/// A pp-number's spelling: prefix, digits with separators, suffix.
pub fn number(const spelling: string, t: CTarget) -> CEvalResult {
    var *p           = spelling.data()
    var n            = spelling.size()
    var radix: u8    = 10
    var i:     usize = 0
    if n > 1 && p[0] == ('0' as u8) {
        if p[1] == ('x' as u8) || p[1] == ('X' as u8) {
            radix = 16
            i     = 2
        } else if p[1] == ('b' as u8) || p[1] == ('B' as u8) {
            radix = 2
            i     = 2
        } else {
            radix = 8
        }
    }

    // Every digit of the radix's class is taken here, and one past the
    // radix (`09`, `0b2`) is refused by type_integer, so it never reads as
    // the start of a suffix.
    var digits = ""
    while i < n {
        var c = p[i]
        var is_digit_c = if (radix == 16) => (is_hex_digit(c)) else => (is_digit(c))
        if is_digit_c {
            digits.push(c)
            i += 1
            continue
        }

        if c != ('\'' as u8) {
            break
        }

        var next_ok = i + 1 < n
            && (if (radix == 16) => (is_hex_digit(p[i + 1])) else => (is_digit(p[i + 1])))
        if digits.size() == 0 || !next_ok {
            return CEvalResult::bad(MacroFailReason::BadLiteral, spelling)
        }

        i += 1
    }

    if i < n {
        var c = p[i]
        var exponent = if (radix == 16) => (c == ('p' as u8) || c == ('P' as u8))
                       else => (c == ('e' as u8) || c == ('E' as u8))
        if c == ('.' as u8) || exponent {
            return CEvalResult::bad(MacroFailReason::FloatLiteral, spelling)
        }
    }

    var suffix = ""
    while i < n {
        suffix.push(p[i])
        i += 1
    }

    return type_integer(digits, radix, suffix, t)
}

/// A character constant's spelling, quotes included.
pub fn character(const spelling: string, t: CTarget) -> CEvalResult {
    var n = spelling.size()
    if n < 3 || spelling.data()[0] != ('\'' as u8) || spelling.data()[n - 1] != ('\'' as u8) {
        return CEvalResult::bad(MacroFailReason::BadLiteral, spelling)
    }

    var        body_len       = n - 2
    var unsafe *body          = unsafe ((spelling.data() as unsafe *const u8) + 1)
    var        value:   u32   = 0
    var        used:    usize = 1
    if body[0] != ('\\' as u8) {
        value = body[0]
        // A lead byte of a UTF-8 sequence: no single char holds the character.
        if value >= 0x80 {
            return CEvalResult::bad(MacroFailReason::BadLiteral, spelling)
        }
    } else {
        var e = Immediate::Escape(body + 1, body_len - 1)
        used  = 1 + e.len
        value = e.value
        if e.kind == Immediate::EscapeKind::Hex {
            // C's `\x` takes every hex digit that follows; the Kairo table
            // stops at two.
            if e.digits == 0 {
                return CEvalResult::bad(MacroFailReason::BadLiteral, spelling)
            }

            while used < body_len && is_hex_digit(body[used]) {
                if value > 0xFF {
                    return CEvalResult::bad(
                        MacroFailReason::BadLiteral,
                        spelling,
                    )
                }

                value = value << 4 | (Immediate::hex_digit_lut(body[used]) as u32)
                used += 1
            }
        } else if !e.complete() || e.kind == Immediate::EscapeKind::Brace {
            return CEvalResult::bad(MacroFailReason::BadLiteral, spelling)
        } else if e.kind == Immediate::EscapeKind::Unicode && value >= 0x80 {
            return CEvalResult::bad(MacroFailReason::BadLiteral, spelling)
        }

        if value > 0xFF {
            return CEvalResult::bad(MacroFailReason::BadLiteral, spelling)
        }
    }

    if used != body_len {
        return CEvalResult::bad(MacroFailReason::BadLiteral, spelling)
    }

    return CEvalResult::good(
        CValue::of_low(t.plain_char(), value).to(t.int_type()),
    )
}

priv fn expect(const tname:     string,
               t:               CTarget,
               const spelling:  string,
               const want:      string,
               const want_type: string,
               bits:            u32) -> i32 {
    var r = if (spelling.size() > 0 && spelling.data()[0] == ('\'' as u8)) => (character(
                spelling,
                t,
            ))
            else => (number(spelling, t))
    if !r.ok {
        io::println(
            f"CLiteral {tname}: {spelling}: not importable ({r.fail.reason as u8} {r.fail.detail}), expected {want} {want_type}",
        )

        return 1
    }

    if r.value.str() != want || r.value.ty.name() != want_type || r.value.ty.bits != bits {
        io::println(
            f"CLiteral {tname}: {spelling}: got {r.value.str()} {r.value.ty.name()} ({r.value.ty.bits} bits), expected {want} {want_type} ({bits} bits)",
        )

        return 1
    }

    return 0
}

priv fn refuse(const tname:    string,
               t:              CTarget,
               const spelling: string,
               want:           MacroFailReason) -> i32 {
    var r = if (spelling.size() > 0 && spelling.data()[0] == ('\'' as u8)) => (character(
                spelling,
                t,
            ))
            else => (number(spelling, t))
    if r.ok {
        io::println(
            f"CLiteral {tname}: {spelling}: got {r.value.str()} {r.value.ty.name()}, expected a refusal ({want as u8})",
        )

        return 1
    }

    if r.fail.reason != want {
        io::println(
            f"CLiteral {tname}: {spelling}: refused for {r.fail.reason as u8}, expected {want as u8}",
        )

        return 1
    }

    return 0
}

/// The rows both targets agree on.
priv fn common_rows(const tn: string, t: CTarget) -> i32 {
    var f = 0
    f += expect(tn, t, "0100", "64", "int", 32)
    f += expect(tn, t, "0xFFFFFFFF", "4294967295", "unsigned int", 32)
    f += expect(tn, t, "0x7FFFFFFF", "2147483647", "int", 32)
    f += expect(tn, t, "4294967295U", "4294967295", "unsigned int", 32)
    f += expect(tn, t, "1ULL", "1", "unsigned long long", 64)
    f += expect(tn, t, "1uLL", "1", "unsigned long long", 64)
    f += expect(tn, t, "1LLu", "1", "unsigned long long", 64)
    f += expect(tn, t, "1Lu", "1", "unsigned long", t.long_bits)
    f += expect(tn, t, "1ll", "1", "long long", 64)
    f += expect(
        tn,
        t,
        "0xFFFFFFFFFFFFFFFFULL",
        "18446744073709551615",
        "unsigned long long",
        64,
    )

    f += expect(
        tn,
        t,
        "9223372036854775807LL",
        "9223372036854775807",
        "long long",
        64,
    )

    f += expect(tn, t, "0b101", "5", "int", 32)
    f += expect(
        tn,
        t,
        "0B11111111111111111111111111111111",
        "4294967295",
        "unsigned int",
        32,
    )

    f += expect(tn, t, "1'000", "1000", "int", 32)
    f += expect(tn, t, "0x7'FF", "2047", "int", 32)
    f += expect(tn, t, "0", "0", "int", 32)
    f += expect(tn, t, "'T'", "84", "int", 32)
    f += expect(tn, t, "'\\n'", "10", "int", 32)
    f += expect(tn, t, "'\\0'", "0", "int", 32)
    f += expect(tn, t, "'\\x41'", "65", "int", 32)
    f += expect(tn, t, "'\\x041'", "65", "int", 32)
    f += expect(tn, t, "'\\101'", "65", "int", 32)
    f += expect(tn, t, "'\\''", "39", "int", 32)
    f += expect(tn, t, "'\\xFF'", "-1", "int", 32)
    f += refuse(tn, t, "1.5", MacroFailReason::FloatLiteral)
    f += refuse(tn, t, "1e5", MacroFailReason::FloatLiteral)
    f += refuse(tn, t, "0x1p3", MacroFailReason::FloatLiteral)
    f += refuse(tn, t, ".5", MacroFailReason::FloatLiteral)
    f += refuse(tn, t, "1lL", MacroFailReason::BadLiteral)
    f += refuse(tn, t, "1uu", MacroFailReason::BadLiteral)
    f += refuse(tn, t, "1LLL", MacroFailReason::BadLiteral)
    f += refuse(tn, t, "1u8", MacroFailReason::BadLiteral)
    f += refuse(tn, t, "09", MacroFailReason::BadLiteral)
    f += refuse(tn, t, "0b2", MacroFailReason::BadLiteral)
    f += refuse(tn, t, "0x", MacroFailReason::BadLiteral)
    f += refuse(tn, t, "1'", MacroFailReason::BadLiteral)
    f += refuse(tn, t, "0x'1", MacroFailReason::BadLiteral)
    f += refuse(tn, t, "9223372036854775808", MacroFailReason::LiteralTooLarge)
    f += refuse(
        tn,
        t,
        "18446744073709551616U",
        MacroFailReason::LiteralTooLarge,
    )

    f += refuse(tn, t, "L'x'", MacroFailReason::BadLiteral)
    f += refuse(tn, t, "'ab'", MacroFailReason::BadLiteral)
    f += refuse(tn, t, "'\\q'", MacroFailReason::BadLiteral)
    f += refuse(tn, t, "'\\x100'", MacroFailReason::BadLiteral)
    return f
}

/// Every row on LP64 (x86_64 Linux) and LLP64 (x86_64 Windows), checked
/// against clang 23 with `static_assert` on value and `decltype`.
pub fn Test() -> i32 {
    var l = test_target_lp64()
    var w = test_target_llp64()
    var f = common_rows("lp64", l) + common_rows("llp64", w)
    f += expect("lp64", l, "0xC0000005L", "3221225477", "long", 64)
    f += expect("lp64", l, "10035L", "10035", "long", 64)
    f += expect("lp64", l, "2147483648", "2147483648", "long", 64)
    f += expect("lp64", l, "0x80000000", "2147483648", "unsigned int", 32)
    f += expect(
        "lp64",
        l,
        "0x8000000000000000",
        "9223372036854775808",
        "unsigned long",
        64,
    )

    f += refuse("lp64", l, "1i64", MacroFailReason::BadLiteral)
    f += expect(
        "lp64",
        l,
        "0xFFFFFFFFFFFFFFFFLL",
        "18446744073709551615",
        "unsigned long long",
        64,
    )

    f += refuse(
        "lp64",
        l,
        "9223372036854775808LL",
        MacroFailReason::LiteralTooLarge,
    )

    f += expect("llp64", w, "0xC0000005L", "3221225477", "unsigned long", 32)
    f += expect("llp64", w, "10035L", "10035", "long", 32)
    f += expect("llp64", w, "2147483648", "2147483648", "long long", 64)
    f += expect(
        "llp64",
        w,
        "0x8000000000000000",
        "9223372036854775808",
        "unsigned long long",
        64,
    )

    f += expect("llp64", w, "1i8", "1", "signed char", 8)
    f += expect("llp64", w, "1ui8", "1", "unsigned char", 8)
    f += expect("llp64", w, "1i16", "1", "short", 16)
    f += expect("llp64", w, "1i32", "1", "int", 32)
    f += expect("llp64", w, "1ui32", "1", "unsigned int", 32)
    f += expect("llp64", w, "1i64", "1", "long long", 64)
    f += expect("llp64", w, "1ui64", "1", "unsigned long long", 64)
    f += expect("llp64", w, "200i8", "-56", "signed char", 8)
    f += expect("llp64", w, "0xFFFFFFFFFFFFFFFFLL", "-1", "long long", 64)
    f += refuse("llp64", w, "256i8", MacroFailReason::LiteralTooLarge)
    f += refuse("llp64", w, "1i128", MacroFailReason::BadLiteral)
    return f
}
