/// --- The Kairo Project ---------------------------- Lexer/Immediate.k --- ///
///
///   ImmediateTable: the evaluated literal and identifier values of a file.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/SmallVector.h"
ffi "c++" import "Native/Int128.hh" // kairo::wide: 64x64 -> 128 multiply-add
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "vector"

import Lexer::ImmBig::{
    ImmBigFloat,
    ImmBigInt,
    Int128,
}
import Location::SourceManager::SourceManager
import Location::SourceRange::SourceRange
import Memory::ArenaList::ArenaList
import Support::EvalHash::{
    compute_hash,
    to_hex_string,
}
import Support::FlagSet::{
    FlagBit,
    FlagSet,
}
import Support::Limits::U32_MAX
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenBuffer::TokenBuffer
import Token::TokenKind::TokenKind
import std
import std::c_char

/// A float literal's value while it is lexed: f128 on every host (software,
/// compiler-rt's *tf* builtins). One type everywhere, so a literal lexes to the same
/// value whichever host compiled it; f80 exists only where `long double` is x87, and
/// on every other host it would be a P003E.
pub type ImmFloat = f128

/// TODO: change suffixes to Tokens itself rather then SourceRange since we
///       don't want to reparse and a Token is smaller (32 bytes vs 64 bytes)


pub module Immediate {
    /// digit value of an ASCII code point in any base up to 36:
    /// '0'-'9' -> 0-9, 'A'-'Z' and 'a'-'z' -> 10-35, else 0xFF.
    pub inline static fn digit_table_value(c: usize) -> u8 {
        if c >= 48 && c <= 57 { // '0'-'9'
            return (c - 48) as u8
        }

        if c >= 65 && c <= 90 { // 'A'-'Z'
            return (c - 65 + 10) as u8
        }

        if c >= 97 && c <= 122 { // 'a'-'z'
            return (c - 97 + 10) as u8
        }

        return 0xFF
    }

    /// value of a hex digit byte: '0'-'9' -> 0-9, 'A'-'F' and 'a'-'f'
    /// -> 10-15, 0xFF for any other byte.
    pub inline static fn hex_digit_lut(b: u8) -> u8 {
        if b >= 48 && b <= 57 { // '0'-'9'
            return b - 48
        }

        if b >= 65 && b <= 70 { // 'A'-'F'
            return b - 65 + 10
        }

        if b >= 97 && b <= 102 { // 'a'-'f'
            return b - 97 + 10
        }

        return 0xFF
    }

    /// fast digit lookup with base validation
    ///
    /// ### Parameters
    /// - `c`: character to look up
    /// - `base`: numeric base (2, 8, 10, 16)
    ///
    /// ### Returns
    /// digit value or 0xFF if invalid
    pub inline static fn get_digit_value(c: u8, base: u8) -> u8 {
        if c >= 128 {
            return 0xFF
        }

        var val = digit_table_value(c as usize)
        if val >= base {
            return 0xFF
        }

        return val
    }

    /// determines bit width and signedness from integer suffix
    ///
    /// ### Parameters
    /// - `suffix`: the suffix text (e.g., "u64", "i32")
    /// - `is_unsigned`: output: set to true if unsigned suffix
    ///
    /// ### Returns
    /// bit width, or 0 if no valid suffix
    pub static fn parse_int_suffix(const suffix: string, @inout is_unsigned: bool) -> u16 {
        var len = suffix.size()
        if len == 0 {
            return 0
        }

        var *data       = suffix.data()
        var idx:  usize = 0

        is_unsigned = false

        // check for u/i prefix
        if data[0] == ('u' as u8) || data[0] == ('U' as u8) {
            is_unsigned = true
            idx         = 1
        } else if data[0] == ('i' as u8) || data[0] == ('I' as u8) {
            is_unsigned = false
            idx         = 1
        } else {
            return 0
        }

        if idx >= len {
            return 0
        }

        // parse the number part
        var bits: u64 = 0
        while idx < len {
            var c = data[idx]
            if c < ('0' as u8) || c > ('9' as u8) {
                return 0
            }

            bits = bits * 10 + ((c - ('0' as u8)) as u64)
            if bits > 65535 {
                return 0
            }

            ++idx
        }

        return bits as u16
    }

    /// determines bit width from float suffix
    ///
    /// ### Parameters
    /// - `suffix`: the suffix text (e.g., "f32", "f64", "f128")
    ///
    /// ### Returns
    /// bit width, or 0 if no valid suffix
    pub static fn parse_float_suffix(const suffix: string) -> u32 {
        var len = suffix.size()
        if len == 0 {
            return 0
        }

        var *data = suffix.data()

        // must start with 'f' or 'F'
        if data[0] != ('f' as u8) && data[0] != ('F' as u8) {
            return 0
        }

        if len == 1 {
            return 0
        }

        // parse the number part
        var bits: u64 = 0
        for var idx: usize = 1; idx < len; ++idx {
            var c = data[idx]
            if c < ('0' as u8) || c > ('9' as u8) {
                return 0
            }

            bits = bits * 10 + ((c - ('0' as u8)) as u64)
            if bits > U32_MAX {
                return 0
            }
        }

        return bits as u32
    }

    /// IntData::flags' bits. The values are part of the stored byte: the AST
    /// archive writes `flags` as is and code outside the lexer tests these
    /// masks, so a bit never moves.
    pub enum IntFlags derives u8 {
        Unsigned    = 1 << 0,
        Negative    = 1 << 1, ///< no writer sets it: a sign is its own token
        IsBig       = 1 << 2, ///< the value is wider than 128 bits, held in `big`
        HasSuffix   = 1 << 3,
        HasPrefix   = 1 << 4, ///< `0x`, `0b` or `0o`
        PointerSize = 1 << 5, ///< `usize` / `isize`; Unsigned tells which
    }

    /// FloatData::flags' bits, with the same stability rule as IntFlags. The
    /// two sets number differently: bit 3 is IntFlags::HasSuffix but
    /// FloatFlags::UseBigFloat.
    pub enum FloatFlags derives u8 {
        HasExponent = 1 << 0,
        Negative    = 1 << 1, ///< no writer sets it: a sign is its own token
        IsHex       = 1 << 2, ///< a `0x` float, whose exponent is base 2
        UseBigFloat = 1 << 3, ///< the value is held in `big_float`
        HasSuffix   = 1 << 4,
    }

    pub class IntData {
        pub var body:   SourceRange
        pub var prefix: SourceRange
        pub var suffix: SourceRange

        pub var value_lo: u64
        pub var value_hi: u64
        pub var big:      *ImmBigInt? = null

        pub var bits: u16
        pub var base: u8
        /// IntFlags bits. Stored as the plain byte the archive writes; read
        /// and write it through the accessors below.
        pub var flags: u8

        fn IntData(self) {
            self.value_lo = 0
            self.value_hi = 0
            self.bits     = 0
            self.base     = 10
            self.flags    = 0
        }

        pub inline fn flag_set(const self) -> FlagSet<IntFlags, u8> {
            var s = FlagSet<IntFlags, u8>()
            s.bits = self.flags
            return s
        }

        pub inline fn has_flag(const self, f: IntFlags) -> bool {
            return self.flag_set().has(f)
        }

        pub inline fn set_flag(self, f: IntFlags) {
            self.flags = self.flag_set().plus(f).bits
        }

        pub inline fn clear_flag(self, f: IntFlags) {
            var s = self.flag_set()
            s.clear(f)
            self.flags = s.bits
        }

        /// Replaces every flag with `s`.
        pub inline fn assign_flags(self, s: FlagSet<IntFlags, u8>) {
            self.flags = s.bits
        }

        /// The magnitude as a hex float number text, `0x<limbs>p0`: the form
        /// read_float_text takes, exact at any width (wider than 128 bits
        /// from `big`'s limbs).
        pub fn float_text(self) -> string {
            var limbs: [u64]
            if self.big != &null {
                var *b = unwrap!(self.big)
                for var i: usize = 0; i < b->limbs.size(); ++i {
                    limbs.push(b->limbs[i])
                }
            } else {
                limbs.push(self.value_lo)
                limbs.push(self.value_hi)
            }

            var text = "0x"
            for var i = limbs.size(); i > 0; --i {
                var limb: u64 = limbs[i - 1]
                for var k: u64 = 0; k < 16; ++k {
                    var nib = ((limb >> (60 - 4 * k)) & 0xF) as u8
                    if nib < 10 {
                        text.push(('0' as u8) + nib)
                    } else {
                        text.push(('a' as u8) + (nib - 10))
                    }
                }
            }

            text.push_string("p0")
            return text
        }

        /// decodes the literal text into value_lo/value_hi/big.
        ///
        /// ### Parameters
        /// - `tbl`: the owning table, whose in-flight counter brackets the run.
        fn evaluate(self, sm: *SourceManager, tbl: *ImmediateTable) {
            tbl->begin_evaluation()

            // reset values
            self.value_lo = 0
            self.value_hi = 0

            if self.big != &null {
                @destroy self.big
                self.big = &null
            }

            self.clear_flag(IntFlags::IsBig)

            var body_text = sm->get_text(self.body)
            var body_len  = body_text.size()

            if body_len == 0 {
                tbl->end_evaluation()
                return
            }

            var *data    = body_text.data()
            var base_u64 = (self.base as u64)

            // phase 1: try to fit in 64 bits
            var overflow_hi: u64   = 0
            var overflowed:  bool  = false
            var idx:         usize = 0

            while idx < body_len {
                var c = data[idx]
                ++idx

                // skip underscores
                if c == ('_' as u8) {
                    continue
                }

                var digit = get_digit_value(c, self.base)
                if digit == 0xFF {
                    continue
                }

                if Int128::mul_add_64(
                    &self.value_lo,
                    base_u64,
                    digit,
                    &overflow_hi,
                ) {
                    overflowed = true
                    break
                }
            }

            if !overflowed {
                // fits in 64 bits
                self.value_hi = 0
            } else {
                // phase 2: try to fit in 128 bits
                self.value_lo = 0
                self.value_hi = 0

                var in_128: bool = true
                idx = 0

                while idx < body_len {
                    var c = data[idx]
                    ++idx

                    if c == ('_' as u8) {
                        continue
                    }

                    var digit = get_digit_value(c, self.base)
                    if digit == 0xFF {
                        continue
                    }

                    if Int128::mul_add_128(
                        &self.value_lo,
                        &self.value_hi,
                        base_u64,
                        digit,
                    ) {
                        in_128 = false
                        break
                    }
                }

                if !in_128 {
                    // phase 3: use ImmBigInt
                    self.set_flag(IntFlags::IsBig)

                    self.big = @create ImmBigInt(256)
                    idx      = 0

                    while idx < body_len {
                        var c = data[idx]
                        ++idx

                        if c == ('_' as u8) {
                            continue
                        }

                        var digit = get_digit_value(c, self.base)
                        if digit == 0xFF {
                            continue
                        }

                        self.big->mul_add(base_u64, digit)
                    }

                    // copy lo/hi from ImmBigInt for convenience
                    self.value_lo = self.big->lo64()
                    self.value_hi = self.big->hi64()
                }
            }

            // parse suffix to determine bit width and signedness
            if self.has_flag(IntFlags::HasSuffix) {
                var suffix_text       = sm->get_text(self.suffix)
                var is_unsigned: bool = false
                var suffix_bits = parse_int_suffix(suffix_text, &is_unsigned)

                if suffix_bits > 0 {
                    self.bits = suffix_bits
                    if is_unsigned {
                        self.set_flag(IntFlags::Unsigned)
                    } else {
                        self.clear_flag(IntFlags::Unsigned)
                    }
                } else if suffix_text == "usize" || suffix_text == "isize" {
                    // No width of its own: the target's pointer width, which only
                    // Sema knows. Without the mark the literal fell through to the
                    // minimum-width inference below and `1usize` was an i8.
                    self.set_flag(IntFlags::PointerSize)
                    if suffix_text == "usize" {
                        self.set_flag(IntFlags::Unsigned)
                    } else {
                        self.clear_flag(IntFlags::Unsigned)
                    }
                }
            }

            // infer minimum bit width if no suffix
            if self.bits == 0 {
                if self.big != &null {
                    var actual_bits = self.big->bit_width()
                    // round up to next power of 2
                    if actual_bits <= 128 {
                        self.bits = 128
                    } else if actual_bits <= 256 {
                        self.bits = 256
                    } else if actual_bits <= 512 {
                        self.bits = 512
                    } else if actual_bits <= 1024 {
                        self.bits = 1024
                    } else {
                        self.bits = ((actual_bits) + 63 & ~(63 as usize)) as u16
                    }
                } else if self.value_hi != 0 {
                    self.bits = 128
                } else {
                    // calculate actual bit width needed for value_lo
                    if self.value_lo == 0 {
                        self.bits = 8
                    } else {
                        var bit_width: usize = 64 - (__builtin_clz(
                            self.value_lo,
                        ) as usize)

                        if bit_width <= 8 {
                            self.bits = 8
                        } else if bit_width <= 16 {
                            self.bits = 16
                        } else if bit_width <= 32 {
                            self.bits = 32
                        } else {
                            self.bits = 64
                        }
                    }
                }
            }

            tbl->end_evaluation()
        }

        fn to_string(self, sm: *SourceManager) -> string {
            var body_str   = sm->get_text(self.body)
            var prefix_str = sm->get_text(self.prefix)
            var suffix_str = sm->get_text(self.suffix)

            return f"IntData(base={(self.base) as u64}, body='{body_str}', prefix='{prefix_str}', suffix='{suffix_str}', flags=0x{to_hex_string((self.flags as u64))}, bits={self.bits}, value_lo=0x{to_hex_string((self.value_lo as u64))}, value_hi=0x{to_hex_string((self.value_hi as u64))})\n"
        }

        // Move-only: the destructor frees `big`, so a copy would free it twice.
        // The source is left owning nothing.
        @move fn IntData(self, other: Self) {
            self.body     = other.body
            self.prefix   = other.prefix
            self.suffix   = other.suffix
            self.value_lo = other.value_lo
            self.value_hi = other.value_hi
            self.big      = other.big
            self.bits     = other.bits
            self.base     = other.base
            self.flags    = other.flags
            other.big     = &null
        }

        fn op finally (self) {
            if self.big != &null {
                @destroy self.big
                self.big = &null
            }
        }
    }

    pub class FloatData {
        pub var body:   SourceRange
        pub var prefix: SourceRange
        pub var suffix: SourceRange

        pub var bits: u32
        pub var base: u8
        /// FloatFlags bits. Stored as the plain byte the archive writes; read
        /// and write it through the accessors below.
        pub var flags: u8

        pub var value_ieee: ImmFloat      = 0.0
        pub var big_float:  *ImmBigFloat? = null

        fn FloatData(self) {
            self.bits  = 0
            self.base  = 10
            self.flags = 0
        }

        pub inline fn flag_set(const self) -> FlagSet<FloatFlags, u8> {
            var s = FlagSet<FloatFlags, u8>()
            s.bits = self.flags
            return s
        }

        pub inline fn has_flag(const self, f: FloatFlags) -> bool {
            return self.flag_set().has(f)
        }

        pub inline fn set_flag(self, f: FloatFlags) {
            self.flags = self.flag_set().plus(f).bits
        }

        pub inline fn clear_flag(self, f: FloatFlags) {
            var s = self.flag_set()
            s.clear(f)
            self.flags = s.bits
        }

        /// Replaces every flag with `s`.
        pub inline fn assign_flags(self, s: FlagSet<FloatFlags, u8>) {
            self.flags = s.bits
        }

        /// The literal as one number, the form both C++ (a suffix appended)
        /// and read_float_text take: separators dropped, a hex one with its
        /// prefix (`0x` when it has none) and a `p` exponent (`p0` added), a
        /// decimal one with a `.` or an exponent (`.0` added). `sep` is set
        /// when the body had a separator.
        pub fn number_text(self, sm: *SourceManager, sep: *bool) -> string {
            var body   = sm->get_text(self.body)
            var hex    = self.has_flag(FloatFlags::IsHex)
            var digits = ""
            var point  = false
            for var i: usize = 0; i < body.size(); ++i {
                var ch = body.data()[i]
                if ch == ('_' as u8) {
                    *sep = true
                    continue
                }

                if ch == ('.' as u8) {
                    point = true
                }

                if !hex && (ch == ('e' as u8) || ch == ('E' as u8)) {
                    point = true
                }

                if hex && (ch == ('p' as u8) || ch == ('P' as u8)) {
                    point = true
                }

                digits.push(ch)
            }

            if hex {
                var pre = "0x"
                if self.prefix.is_valid() {
                    pre = sm->get_text(self.prefix)
                }

                digits = pre + digits
                if !point {
                    digits += "p0"
                }
            } else if !point {
                digits += ".0"
            }

            return digits
        }

        /// decodes the literal text into value_ieee / big_float.
        ///
        /// ### Parameters
        /// - `tbl`: the owning table, whose in-flight counter brackets the run.
        fn evaluate(self, sm: *SourceManager, tbl: *ImmediateTable) {
            tbl->begin_evaluation()

            self.value_ieee = 0.0

            if self.big_float != &null {
                @destroy self.big_float
                self.big_float = &null
            }

            self.clear_flag(FloatFlags::UseBigFloat)

            var body_text = sm->get_text(self.body)
            var body_len  = body_text.size()

            if body_len == 0 {
                tbl->end_evaluation()
                return
            }

            var *data  = body_text.data()
            var is_hex = self.has_flag(FloatFlags::IsHex)

            // parsing state
            var integer_part:     u64  = 0
            var frac_numerator:   u64  = 0
            var frac_digits:      i32  = 0
            var exp_value:        i64  = 0
            var exp_negative:     bool = false
            var integer_overflow: bool = false
            var frac_overflow:    bool = false

            var idx:     usize = 0
            var base_u64       = (self.base as u64)

            // parse integer part
            while idx < body_len {
                var c = data[idx]

                if c == ('_' as u8) {
                    ++idx
                    continue
                }

                if c == ('.' as u8) {
                    ++idx
                    break
                }

                // check for exponent start
                if is_hex {
                    if c == ('p' as u8) || c == ('P' as u8) {
                        break
                    }
                } else {
                    if c == ('e' as u8) || c == ('E' as u8) {
                        break
                    }
                }

                var digit = get_digit_value(c, self.base)
                if digit == 0xFF {
                    break
                }

                if !integer_overflow {
                    var old = integer_part
                    integer_part = integer_part * base_u64 + (digit as u64)
                    if integer_part < old {
                        integer_overflow = true
                    }
                }

                ++idx
            }

            // check if we just consumed a dot
            var consumed_dot = idx > 0 && data[idx - 1] == ('.' as u8)

            // parse fractional part
            if consumed_dot {
                while idx < body_len {
                    var c = data[idx]

                    if c == ('_' as u8) {
                        ++idx
                        continue
                    }

                    // check for exponent start
                    if is_hex {
                        if c == ('p' as u8) || c == ('P' as u8) {
                            break
                        }
                    } else {
                        if c == ('e' as u8) || c == ('E' as u8) {
                            break
                        }
                    }

                    var digit = get_digit_value(c, self.base)
                    if digit == 0xFF {
                        break
                    }

                    if !frac_overflow {
                        var old = frac_numerator
                        frac_numerator = frac_numerator * base_u64 + (digit as u64)
                        if frac_numerator < old {
                            frac_overflow = true
                        } else {
                            ++frac_digits
                        }
                    }

                    ++idx
                }
            }

            // parse exponent
            if idx < body_len {
                var c           = data[idx]
                var is_exp_char = false

                if is_hex {
                    is_exp_char = c == ('p' as u8) || c == ('P' as u8)
                } else {
                    is_exp_char = c == ('e' as u8) || c == ('E' as u8)
                }

                if is_exp_char {
                    ++idx

                    // check for sign
                    if idx < body_len {
                        if data[idx] == ('-' as u8) {
                            exp_negative = true
                            ++idx
                        } else if data[idx] == ('+' as u8) {
                            ++idx
                        }
                    }

                    // parse exponent digits (always base 10, but allow underscores)
                    while idx < body_len {
                        var ec = data[idx]

                        // skip underscores in exponent
                        if ec == ('_' as u8) {
                            ++idx
                            continue
                        }

                        if ec < ('0' as u8) || ec > ('9' as u8) {
                            break
                        }

                        exp_value = exp_value * 10 + ((ec - ('0' as u8)) as i64)
                        ++idx
                    }

                    if exp_negative {
                        exp_value = -exp_value
                    }
                }
            }

            // determine if we need ImmBigFloat
            // thresholds: ImmFloat max exponent is ~4932 (base 10) or ~16383 (base 2)
            var needs_big = integer_overflow || frac_overflow

            if !needs_big {
                if is_hex {
                    needs_big = exp_value > 16383 || exp_value < -16494
                } else {
                    needs_big = exp_value > 4932 || exp_value < -4951
                }
            }

            if needs_big {
                self.set_flag(FloatFlags::UseBigFloat)
                self.big_float           = @create ImmBigFloat()
                self.big_float->is_hex   = is_hex
                self.big_float->exponent = exp_value

                // reparse integer part into ImmBigInt mantissa
                self.big_float->mantissa = ImmBigInt(512)
                idx                      = 0

                var parsing_frac: bool = false

                while idx < body_len {
                    var c = data[idx]

                    if c == ('_' as u8) {
                        ++idx
                        continue
                    }

                    if c == ('.' as u8) {
                        ++idx
                        parsing_frac = true
                        continue
                    }

                    if is_hex {
                        if c == ('p' as u8) || c == ('P' as u8) {
                            break
                        }
                    } else {
                        if c == ('e' as u8) || c == ('E' as u8) {
                            break
                        }
                    }

                    var digit = get_digit_value(c, self.base)
                    if digit == 0xFF {
                        break
                    }

                    self.big_float->mantissa.mul_add(base_u64, digit)

                    // The mantissa takes every digit, so each fractional one
                    // scales it down by one digit: 4 bits of a base-2 exponent
                    // for hex, 1 of a base-10 exponent for decimal.
                    if parsing_frac {
                        self.big_float->exponent -= if is_hex => 4 else => 1
                    }

                    ++idx
                }

                // also compute ImmFloat approximation for convenience
                self.value_ieee = self.compute_float_approx(
                    integer_part,
                    frac_numerator,
                    frac_digits,
                    exp_value,
                    is_hex,
                    base_u64,
                    integer_overflow,
                    frac_overflow,
                )
            } else {
                // compute ImmFloat value directly
                self.value_ieee = self.compute_float(
                    integer_part,
                    frac_numerator,
                    frac_digits,
                    exp_value,
                    is_hex,
                    base_u64,
                )
            }

            // parse suffix
            if self.has_flag(FloatFlags::HasSuffix) {
                var suffix_text = sm->get_text(self.suffix)
                var suffix_bits = parse_float_suffix(suffix_text)

                if suffix_bits > 0 {
                    self.bits = suffix_bits
                }
            }

            // default to f64 if no suffix
            if self.bits == 0 {
                self.bits = 64
            }

            tbl->end_evaluation()
        }

        /// computes ImmFloat value from parsed components
        ///
        /// used when value fits in extended precision
        priv fn compute_float(self,
                              integer_part:   u64,
                              frac_numerator: u64,
                              frac_digits:    i32,
                              exp_value:      i64,
                              is_hex:         bool,
                              base:           u64) -> ImmFloat {
            var result: ImmFloat = (integer_part as ImmFloat)

            // add fractional part
            if frac_digits > 0 {
                var frac:    ImmFloat = (frac_numerator as ImmFloat)
                var divisor: ImmFloat = 1.0

                for var i: i32 = 0; i < frac_digits; ++i {
                    divisor *= (base as ImmFloat)
                }

                result += frac / divisor
            }

            // apply exponent
            if exp_value != 0 {
                // use ldexp for binary exponent (hex floats)
                // use pow for decimal exponent
                if is_hex {
                    // hex float: exponent is base-2
                    if exp_value > 0 {
                        for var i: i64 = 0; i < exp_value; ++i {
                            result *= 2.0
                        }
                    } else {
                        for var i: i64 = 0; i < -exp_value; ++i {
                            result /= 2.0
                        }
                    }
                } else {
                    // decimal: exponent is base-10
                    if exp_value > 0 {
                        for var i: i64 = 0; i < exp_value; ++i {
                            result *= 10.0
                        }
                    } else {
                        for var i: i64 = 0; i < -exp_value; ++i {
                            result /= 10.0
                        }
                    }
                }
            }

            return result
        }

        /// computes approximate ImmFloat value when ImmBigFloat is used
        ///
        /// provides a best-effort approximation even for huge values
        priv fn compute_float_approx(self,
                                     integer_part:     u64,
                                     frac_numerator:   u64,
                                     frac_digits:      i32,
                                     exp_value:        i64,
                                     is_hex:           bool,
                                     base:             u64,
                                     integer_overflow: bool,
                                     frac_overflow:    bool) -> ImmFloat {
            // for overflowed values, we can still get a rough approximation
            // by using the last computed value and scaling

            var result: ImmFloat

            if integer_overflow {
                // integer_part wrapped, use max u64 as approximation base
                result = (0xFFFFFFFFFFFFFFFF)
            } else {
                result = (integer_part as ImmFloat)
            }

            if frac_digits > 0 && !frac_overflow {
                var frac:    ImmFloat = (frac_numerator as ImmFloat)
                var divisor: ImmFloat = 1.0

                for var i: i32 = 0; i < frac_digits; ++i {
                    divisor *= (base as ImmFloat)
                }

                result += frac / divisor
            }

            // apply exponent with saturation
            if exp_value != 0 {
                var exp_base: ImmFloat = if is_hex => 2.0 else => 10.0

                // clamp to avoid infinity in intermediate calcs
                var clamped_exp = exp_value
                if is_hex {
                    if clamped_exp > 16383 {
                        clamped_exp = 16383
                    }

                    if clamped_exp < -16494 {
                        clamped_exp = -16494
                    }
                } else {
                    if clamped_exp > 4932 {
                        clamped_exp = 4932
                    }

                    if clamped_exp < -4951 {
                        clamped_exp = -4951
                    }
                }

                if clamped_exp > 0 {
                    for var i: i64 = 0; i < clamped_exp; ++i {
                        result *= exp_base
                    }
                } else {
                    for var i: i64 = 0; i < -clamped_exp; ++i {
                        result /= exp_base
                    }
                }
            }

            return result
        }

        fn to_string(self, sm: *SourceManager) -> string {
            var body_str   = sm->get_text(self.body)
            var prefix_str = sm->get_text(self.prefix)
            var suffix_str = sm->get_text(self.suffix)

            return f"FloatData(base={(self.base) as u64}, body='{body_str}', prefix='{prefix_str}', suffix='{suffix_str}', flags=0x{to_hex_string((self.flags as u64))}, bits={self.bits}, value_ieee={(self.value_ieee as f64)})\n"
        }

        // Move-only: the destructor frees `big_float`, so a copy would free it
        // twice. The source is left owning nothing.
        @move fn FloatData(self, other: Self) {
            self.body       = other.body
            self.prefix     = other.prefix
            self.suffix     = other.suffix
            self.bits       = other.bits
            self.base       = other.base
            self.flags      = other.flags
            self.value_ieee = other.value_ieee
            self.big_float  = other.big_float
            other.big_float = &null
        }

        fn op finally (self) {
            if self.big_float != &null {
                @destroy self.big_float
                self.big_float = &null
            }
        }
    }

    /// A text literal's prefix letters, one bit each; a literal's set of them
    /// is a FlagSet (Support/FlagSet.k), empty for none, so `rf` is both.
    /// Bytes (`b"..."`) stands alone: the lexer reports `br` and `bf`.
    pub enum TextPrefixKind derives u8 {
        Format = 1 << 0,
        Raw    = 1 << 1,
        Bytes  = 1 << 2,
    }

    /// One f-string hole beyond what `exprs` carries: the format spec after
    /// the `:` (an invalid range when none was written) and, for a
    /// self-documenting hole `{x=}`, the source text printed ahead of the
    /// value (invalid otherwise). Parallel to `exprs`.
    pub struct HoleSpec {
        pub var spec: SourceRange
        pub var doc:  SourceRange
    }

    /// What a string and a character literal both record: lex_text fills it
    /// the same way for either quote.
    pub class TextData {
        /// Each f-string hole's expression tokens, with the range from `{` to
        /// `}`. The literal owns the TokenBuffers, wherever they were
        /// allocated, and frees them.
        pub var exprs: llvm::SmallVector<(*TokenBuffer<16>, SourceRange), 4>
        pub var holes: llvm::SmallVector<HoleSpec, 4>                        ///< parallel to exprs

        pub var body:        SourceRange ///< the text between the quotes
        pub var prefix:      Token
        pub var suffix:      Token
        pub var next:        u32                         = u32::MAX ///< the next segment of a chain of adjacent strings; u32::MAX ends it
        pub var prefix_kind: FlagSet<TextPrefixKind, u8>

        fn TextData(self) = default

        // Move-only: the destructor frees every expression TokenBuffer in
        // `exprs`, so a copy would free them twice. The source's `exprs` is
        // cleared so its destructor frees nothing.
        @move fn TextData(self, other: Self) {
            self.exprs.swap(&other.exprs)
            self.holes       = std::move(other.holes)
            self.body        = other.body
            self.prefix      = other.prefix
            self.suffix      = other.suffix
            self.next        = other.next
            self.prefix_kind = other.prefix_kind
            other.exprs.clear()
        }

        fn op finally (self) {
            for var i: usize = 0; i < self.exprs.size(); ++i {
                if !is_null_addr(self.exprs[i].0) {
                    @destroy self.exprs[i].0
                }
            }
        }
    }

    pub class StringData derives TextData {
        /// OWNED-TEXT representation for synthesized strings (stringify! on
        /// synthesized tokens, file!, future gensym): bytes live in
        /// ImmediateTable::synth_names (ArenaList, pointers never move).
        /// When owned_ptr is set it is the authoritative text; `body` may
        /// ADDITIONALLY be valid when the text is also a contiguous source
        /// slice (lets unstringify! re-lex without owned-text lexing support).
        pub var owned_ptr: kairo::std::ConstPtr<u8> = &null
        pub var owned_len: u32                      = 0

        pub fn has_owned_text(const self) -> bool {
            return self.owned_ptr != &null
        }
    }

    pub class CharData derives TextData { }

    /// What the letter after a backslash introduces.
    pub enum EscapeKind derives u8 {
        Unknown, ///< no escape starts with this letter
        Char,    ///< one letter for one character: `\n`, `\t`, `\"`, `\b`, ...
        Brace,   ///< `\{` / `\}`: the lexer admits these only in f-strings
        Hex,     ///< `\xHH`: exactly 2 hex digits, the value is a code point
        Unicode, ///< `\uHHHH` / `\UHHHHHHHH`: exactly 4 / 8 hex digits
        Octal,   ///< `\o`, `\oo`, `\ooo`: 1 to 3 octal digits, the first is the letter
    }

    /// one backslash escape: the single table of what an escape
    /// means, for the lexer that validates escapes and for every pass
    /// that decodes literal text.
    ///
    /// Bytes only: a digit is an ASCII byte, so a non-ASCII
    /// character ends a digit run. Hex digits stop at `want`, octal
    /// ones at 3. Nothing is checked beyond the digit run: a short
    /// run, a value above U+10FFFF or a surrogate is the caller's to
    /// judge.
    pub class Escape {
        pub var kind:   EscapeKind = EscapeKind::Unknown
        pub var value:  u32        = 0 ///< the code point; the digits' value as far as they were read
        pub var len:    usize      = 0 ///< bytes read after the backslash: the letter (1 byte unless Unknown) and the digits
        pub var digits: usize      = 0 ///< hex or octal digits read (Octal counts its letter)
        pub var want:   usize      = 0 ///< hex digits the form takes: 2, 4 or 8; 0 for every other kind

        /// Reads the escape at `p`, the `n` bytes after a backslash. With
        /// `n` == 0 it is Unknown with len 0.
        pub fn Escape(self, p: kairo::std::ConstPtr<u8>, n: usize) {
            if n == 0 {
                return
            }

            var c = p[0]
            self.len = 1
            match c {
                case 0x6e /* 'n' */ {
                    self.kind  = EscapeKind::Char
                    self.value = 0x0a
                } case 0x72 /* 'r' */ {
                    self.kind  = EscapeKind::Char
                    self.value = 0x0d
                } case 0x74 /* 't' */ {
                    self.kind  = EscapeKind::Char
                    self.value = 0x09
                } case 0x76 /* 'v' */ {
                    self.kind  = EscapeKind::Char
                    self.value = 0x0b
                } case 0x66 /* 'f' */ {
                    self.kind  = EscapeKind::Char
                    self.value = 0x0c
                } case 0x61 /* 'a' */ {
                    self.kind  = EscapeKind::Char
                    self.value = 0x07
                } case 0x62 /* 'b' */ {
                    self.kind  = EscapeKind::Char
                    self.value = 0x08
                } case 0x27, 0x22, 0x5c /* quote, double quote, backslash */ {
                    self.kind  = EscapeKind::Char
                    self.value = c as u32
                } case 0x7b, 0x7d /* '{', '}' */ {
                    self.kind  = EscapeKind::Brace
                    self.value = c as u32
                } case 0x78 /* 'x' */ {
                    self.kind = EscapeKind::Hex
                    self.want = 2
                } case 0x75 /* 'u' */ {
                    self.kind = EscapeKind::Unicode
                    self.want = 4
                } case 0x55 /* 'U' */ {
                    self.kind = EscapeKind::Unicode
                    self.want = 8
                } case 0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37 /* '0'-'7' */ {
                    self.kind   = EscapeKind::Octal
                    self.value  = (c - 0x30) as u32
                    self.digits = 1
                    while self.len < n
                        && self.digits < 3
                        && p[self.len] >= 0x30
                        && p[self.len] <= 0x37 {
                        self.value = self.value << 3 | ((p[self.len] - 0x30) as u32)
                        self.len += 1
                        self.digits += 1
                    }
                } default {
                    self.len = 0 // a lead byte of a longer character, or no escape at all
                }
            }

            while self.digits < self.want && self.len < n {
                var d = hex_digit_lut(p[self.len])
                if d == 0xFF {
                    break
                }

                self.value = self.value << 4 | (d as u32)
                self.len += 1
                self.digits += 1
            }
        }

        /// The escape is whole: a known letter with every digit its form takes.
        pub inline fn complete(const self) -> bool {
            return self.kind != EscapeKind::Unknown && self.digits >= self.want
        }
    }

    /// appends code point `cp` to `out` as UTF-8.
    pub fn push_utf8(cp: u32, out: *[u8]) {
        if cp < 0x80 {
            out->push(cp as u8)
            return
        }

        if cp < 0x800 {
            out->push((0xC0 | cp >> 6) as u8)
            out->push((0x80 | cp & 0x3F) as u8)
            return
        }

        if cp < 0x10000 {
            out->push((0xE0 | cp >> 12) as u8)
            out->push((0x80 | cp >> 6 & 0x3F) as u8)
            out->push((0x80 | cp & 0x3F) as u8)
            return
        }

        out->push((0xF0 | cp >> 18) as u8)
        out->push((0x80 | cp >> 12 & 0x3F) as u8)
        out->push((0x80 | cp >> 6 & 0x3F) as u8)
        out->push((0x80 | cp & 0x3F) as u8)
    }

    /// appends literal text `p` (`n` bytes, between the quotes) to
    /// `out` with every escape decoded; `raw` copies it verbatim.
    ///
    /// Every escape is written as UTF-8, `\xHH` and octal included
    /// (`\xFF` is the two bytes of U+00FF). In a byte string
    /// (`bytes`) an escape is one byte instead, its value: the
    /// lexer admits none above 0xFF there. False on an escape
    /// that is not complete (Escape::complete: an unknown letter, a short
    /// digit run, a backslash at the end), which the lexer has
    /// already reported for source text.
    pub fn decode_escapes(p:     kairo::std::ConstPtr<u8>,
                          n:     usize,
                          raw:   bool,
                          bytes: bool,
                          out:   *[u8]) -> bool {
        var i: usize = 0
        while i < n {
            var b = p[i]
            i += 1
            if raw || b != 0x5c {
                out->push(b)
                continue
            }

            var e = Escape(p + i, n - i)
            if !e.complete() {
                return false
            }

            i += e.len
            if bytes {
                out->push(e.value as u8)
            } else {
                push_utf8(e.value, out)
            }
        }

        return true
    }

    pub class MacroExpansionInfo {
        pub var invoke_range:  SourceRange ///< source range of the invocation site
        pub var def_range:     SourceRange ///< source range in the macro definition body
        pub var original_kind: TokenKind   ///< original token kind before expansion
        pub var original_imm:  u32         ///< original imm index (-1 if none)
        pub var parent_idx:    u32         ///< index of parent MacroExpansionInfo (-1 = root)
        pub var macro_name:    u32         ///< which macro produced this token
    }

    /// descriptor for one interned identifier within a file (fid).
    ///
    /// Unlike the literal sheets (IntData/StringData/CharData/...)
    /// which are append-only pools holding one slot per occurrence,
    /// the identifier sheet is an *interner*: identical spellings
    /// collapse to a single index via ImmediateTable::intern_ident.
    /// A Token of identifier kind stores that index in its `imm` slot,
    /// so identifier equality becomes an O(1) u32 compare within a
    /// file.
    ///
    ///          The text itself is not stored here; it lives as raw UTF-8 in
    ///          ImmediateTable::ident_blob. This descriptor is just the
    ///          `(offset, len)` slice into that blob, which keeps lookups a pure
    ///          byte compare with no per-identifier allocation or decoding.
    pub class IdentData {
        pub var ptr: kairo::std::ConstPtr<u8> = &null ///< raw UTF-8 bytes (into source buffer or sema scratch)
        pub var len: u32                      = 0 ///< byte length of the identifier

        fn IdentData(self) = default
        fn IdentData(self, ptr: kairo::std::ConstPtr<u8>, len: usize) {
            self.ptr = ptr
            self.len = (len as u32)
        }
    }

    /// one slot of the identifier interner's open-addressed hash table.
    ///
    /// 8 bytes (~8 per cache line). `idx == u32::MAX` marks an empty
    /// slot. Collisions are resolved by linear probing; the stored
    /// `hash` lets a probe reject non-matching entries with a single
    /// u32 compare before ever touching the byte blob.
    pub class InternBucket {
        pub var hash: u32 = 0
        pub var idx:  u32 = u32::MAX ///< u32::MAX == empty slot
    }
}

/// Immediate::TextPrefixKind's variants are its FlagSet's bits
/// (Support/FlagSet.k).
extend Immediate::TextPrefixKind impl FlagBit<u8> {
    inline fn bit(const self) -> u8 {
        return self as u8
    }
}

extend Immediate::IntFlags impl FlagBit<u8> {
    inline fn bit(const self) -> u8 {
        return self as u8
    }
}

extend Immediate::FloatFlags impl FlagBit<u8> {
    inline fn bit(const self) -> u8 {
        return self as u8
    }
}

/// The element at `idx` of one of ImmediateTable's lists, null past the end:
/// get<T>() keeps that answer, its callers test the result for null.
fn <E> imm_slot(l: unsafe *ArenaList<E>, idx: u32) -> unsafe *E {
    if (idx as usize) >= l->size() {
        return &null
    }

    return unsafe (l->get(idx as usize) as unsafe *E)
}

pub class ImmediateTable {
    const max_immediates: u32 = u32::MAX

    var int_literals:     unsafe *ArenaList<Immediate::IntData>
    var float_literals:   unsafe *ArenaList<Immediate::FloatData>
    var char_literals:    unsafe *ArenaList<Immediate::CharData>
    var string_literals:  unsafe *ArenaList<Immediate::StringData>
    var macro_expansions: unsafe *ArenaList<Immediate::MacroExpansionInfo>
    var ident_descs:      unsafe *ArenaList<Immediate::IdentData> ///< idx -> (offset,len) into ident_blob
    var synth_names:      unsafe *ArenaList<string> ///< owned bytes for synthesized identifiers
    /// Owned bytes of minted literal bodies (intern_bytes_copy). Not
    /// strings: a byte literal's body need not be UTF-8, and a string
    /// holds UTF-8 only on every builtin library.
    var synth_bytes: unsafe *ArenaList<[u8]> = &null
    ///  (no backing source buffer); ArenaList
    ///  never moves, so raw() ptrs stay stable.
    var ident_buckets:  [Immediate::InternBucket] ///< open-addressed (hash -> idx) table
    var ident_mask:     u32                       = 0 ///< bucket capacity - 1 (power of two); 0 = uninitialized
    var ident_live:     u32                       = 0 ///< number of occupied buckets (load factor)
    var source_manager: *SourceManager?           = null

    /// number of evaluate() calls currently in flight against this table.
    ///
    /// A COUNTER, not a flag. A bool, set on entry and cleared on exit, is
    /// wrong once two evaluations overlap: the first one to finish clears
    /// the flag while the second is still running, and
    /// wait_for_evaluation returns early on live data. A counter only
    /// reads zero when nothing is in flight.
    priv var _evaluating: kairo::std::Atomic<u32> = kairo::std::Atomic<u32>(0)
    /// guards the identifier sheet (`ident_buckets`, `ident_descs`)
    /// against a reader on another thread.
    ///
    /// A table is written by its owner (the file's lexer, then its
    /// parser and Sema interning synthesized names) while other
    /// threads probe it: a parse worker's generic-name fallback reads
    /// an imported file's table (a probe races a bucket
    /// vector the owner is regrowing), and with parallel Sema
    /// a TU reads the tables of everything it imports. Writers
    /// take it exclusively; find_ident shares it. Uncontended it is
    /// one atomic per intern, and only cross-file probes contend.
    /// The *_copy writers take it too, around their synth_names (and
    /// string sheet) push: a table another file's thread writes into
    /// (the builtin root's, by TupleRecords; a header TU's, by a
    /// foreign fill) then needs no outside lock to be safe.
    priv var _ident_mu: kairo::std::SharedMutex

    pub fn initialize(self, sm: *SourceManager) {
        self.source_manager = sm
        self.int_literals = unsafe (@create ArenaList<Immediate::IntData>(
            256,
        ) as unsafe *ArenaList<Immediate::IntData>)

        self.float_literals = unsafe (@create ArenaList<Immediate::FloatData>(
            64,
        ) as unsafe *ArenaList<Immediate::FloatData>)

        self.char_literals = unsafe (@create ArenaList<Immediate::CharData>(
            64,
        ) as unsafe *ArenaList<Immediate::CharData>)

        self.string_literals = unsafe (@create ArenaList<Immediate::StringData>(
            64,
        ) as unsafe *ArenaList<Immediate::StringData>)

        self.macro_expansions = unsafe (@create ArenaList<Immediate::MacroExpansionInfo>(
            256,
        ) as unsafe *ArenaList<Immediate::MacroExpansionInfo>)

        self.ident_descs = unsafe (@create ArenaList<Immediate::IdentData>(
            512,
        ) as unsafe *ArenaList<Immediate::IdentData>)

        self.synth_names = unsafe (@create ArenaList<string>(64) as unsafe *ArenaList<string>)
        kairo::Logger::debug(
            kairo::Logger::Stage::Lexer,
            "ImmediateTable::initialize: initialized with source manager at {sm}",
        )
    }

    fn reset(self) {
        // reset() may run before initialize() (e.g. a lexer reset before its
        // first lex): every list is null until then, so each one is guarded.
        if self.int_literals != &null {
            self.int_literals->clear()
        }

        if self.float_literals != &null {
            self.float_literals->clear()
        }

        if self.char_literals != &null {
            self.char_literals->clear()
        }

        if self.string_literals != &null {
            self.string_literals->clear()
        }

        if self.macro_expansions != &null {
            self.macro_expansions->clear()
        }

        if self.ident_descs != &null {
            self.ident_descs->clear()
        }

        if self.synth_names != &null {
            self.synth_names->clear()
        }

        if self.synth_bytes != &null {
            self.synth_bytes->clear()
        }

        self.ident_buckets.clear()
        self.ident_mask = 0
        self.ident_live = 0
        kairo::Logger::debug(
            kairo::Logger::Stage::Lexer,
            "ImmediateTable::reset: cleared all immediate literals and macro expansions",
        )
    }

    /// marks one evaluate() as entered. Pairs with end_evaluation().
    fn begin_evaluation(self) {
        self._evaluating.fetch_add(1, kairo::std::MemoryOrder::relaxed)
    }

    /// marks one evaluate() as finished.
    ///
    /// Release, so a waiter that observes zero also observes every write
    /// the evaluation made to its immediate.
    fn end_evaluation(self) {
        self._evaluating.fetch_sub(1, kairo::std::MemoryOrder::release)
    }

    pub fn <T> create(self) -> u32 {
        eval if typeof T == Immediate::IntData {
            if self.int_literals->size() > (self.max_immediates as usize) {
                kairo::std::ice_fail(
                    f"ImmediateTable::create<IntData>: overflow at {self.max_immediates}",
                )
            }

            self.int_literals->push(Immediate::IntData())
            return (self.int_literals->size() - 1) as u32
        } else if typeof T == Immediate::FloatData {
            if self.float_literals->size() > (self.max_immediates as usize) {
                kairo::std::ice_fail(
                    f"ImmediateTable::create<FloatData>: overflow at {self.max_immediates}",
                )
            }

            self.float_literals->push(Immediate::FloatData())
            return (self.float_literals->size() - 1) as u32
        } else if typeof T == Immediate::CharData {
            if self.char_literals->size() > (self.max_immediates as usize) {
                kairo::std::ice_fail(
                    f"ImmediateTable::create<CharData>: overflow at {self.max_immediates}",
                )
            }

            self.char_literals->push(Immediate::CharData())
            return (self.char_literals->size() - 1) as u32
        } else if typeof T == Immediate::StringData {
            if self.string_literals->size() > (self.max_immediates as usize) {
                kairo::std::ice_fail(
                    f"ImmediateTable::create<StringData>: overflow at {self.max_immediates}",
                )
            }

            self.string_literals->push(Immediate::StringData())
            return (self.string_literals->size() - 1) as u32
        } else if typeof T == Immediate::MacroExpansionInfo {
            if self.macro_expansions->size() > (self.max_immediates as usize) {
                kairo::std::ice_fail(
                    f"ImmediateTable::create<MacroExpansionInfo>: overflow at {self.max_immediates}",
                )
            }

            self.macro_expansions->push(Immediate::MacroExpansionInfo())
            return (self.macro_expansions->size() - 1) as u32
        } else {
            kairo::std::ice_fail("ImmediateTable::create: unsupported type")
        }
    }

    pub fn <T> get(self, idx: u32) -> unsafe *T {
        eval if typeof T == Immediate::IntData {
            return imm_slot(self.int_literals, idx)
        } else if typeof T == Immediate::FloatData {
            return imm_slot(self.float_literals, idx)
        } else if typeof T == Immediate::CharData {
            return imm_slot(self.char_literals, idx)
        } else if typeof T == Immediate::StringData {
            return imm_slot(self.string_literals, idx)
        } else if typeof T == Immediate::MacroExpansionInfo {
            return imm_slot(self.macro_expansions, idx)
        } else if typeof T == Immediate::IdentData {
            return imm_slot(self.ident_descs, idx)
        } else {
            kairo::std::ice_fail("ImmediateTable::get: unsupported type")
        }
    }

    /// How many macro expansion records the table holds: every record's
    /// index is below it, so a reader can walk them all with get<T>().
    pub fn expansion_count(self) -> u32 {
        if self.macro_expansions == &null {
            return 0
        }

        return self.macro_expansions->size() as u32
    }

    fn <T> pop(self) -> T {
        eval if typeof T == Immediate::IntData {
            return self.int_literals->pop()
        } else if typeof T == Immediate::FloatData {
            return self.float_literals->pop()
        } else if typeof T == Immediate::CharData {
            return self.char_literals->pop()
        } else if typeof T == Immediate::StringData {
            return self.string_literals->pop()
        } else if typeof T == Immediate::MacroExpansionInfo {
            return self.macro_expansions->pop()
        } else {
            kairo::std::ice_fail("ImmediateTable::pop: unsupported type")
        }
    }

    /// A LitInt token at `range` over a fresh IntData slot, for an integer
    /// no lexer read: a builtin macro's result, a primitive limit, a C macro
    /// use whose value Sema writes later through the slot. `range` is also
    /// the slot's body, so the literal's text is the place it came from.
    /// `big` holds a magnitude wider than 128 bits, as the lexer holds one;
    /// the caller sets IsBig in `flags` with it.
    pub fn int_token(self,
                     range: SourceRange,
                     lo:    u64,
                     hi:    u64,
                     bits:  u16,
                     flags: FlagSet<Immediate::IntFlags, u8>,
                     big:   *ImmBigInt? = null) -> Token {
        var        idx = self.create<Immediate::IntData>()
        var unsafe *d  = self.get<Immediate::IntData>(idx)
        d->value_lo = lo
        d->value_hi = hi
        d->bits     = bits
        d->base     = 10
        d->big      = big
        d->assign_flags(flags)
        d->body = range
        return Token(range, TokenKind::LitInt, idx)
    }



    /// interns an identifier from its raw UTF-8 bytes and precomputed hash.
    ///
    /// This is the hot path. The lexer already folds a 32-bit hash
    /// while scanning the identifier, so it is passed in rather than
    /// recomputed here. Lookups are allocation-free: the open-addressed
    /// table is probed by `hash`, a single u32 compare rejects
    /// mismatches, and only a true hash match triggers a byte compare
    /// against the stored bytes. The identifier text is copied into the
    /// blob exactly once, on first sight (a miss); every repeat
    /// occurrence costs only a probe and a memcmp, never an allocation.
    ///
    ///          The returned index is stable for the table's lifetime and is
    ///          what a Token of identifier kind stores in its `imm` slot, making
    ///          identifier equality within a file an O(1) u32 compare. The unique
    ///          identifier count is bounded by the file size, so it can never
    ///          reach MAX_IMMEDIATES; that guard is defensive only.
    ///
    /// ### Parameters
    /// - `data`: raw UTF-8 bytes of the identifier (need not be NUL-terminated).
    /// - `len`: byte length of the identifier.
    /// - `hash`: folded 32-bit hash of those bytes (caller-supplied, e.g. the
    ///   lexer's running HashState). Must be produced consistently for
    ///   a given spelling so identical identifiers collide and dedup.
    ///
    /// ### Returns
    /// the interned index into the identifier sheet.
    pub fn intern_ident(self, data: unsafe *const u8, len: usize, hash: u32) -> u32 {
        var wlock = kairo::std::LockGuard(self._ident_mu)
        if self.ident_mask == 0 {
            self._ident_grow()
        }

        var mask = self.ident_mask
        var slot = hash & mask

        while true {
            var *b = &self.ident_buckets[slot as usize]
            if b->idx == u32::MAX {
                break
            }

            if b->hash == hash && self._ident_eq(b->idx, data, len) {
                return b->idx
            }

            slot = slot + 1 & mask
        }

        if ((self.ident_live as u64) + 1) * 4 >= ((mask as u64) + 1) * 3 {
            self._ident_grow()
            mask = self.ident_mask
            slot = hash & mask
            while self.ident_buckets[slot as usize].idx != u32::MAX {
                slot = slot + 1 & mask
            }
        }

        var idx = (self.ident_descs->size() as u32)
        if idx >= self.max_immediates {
            kairo::std::ice_fail(
                f"ImmediateTable::intern_ident: overflow at {self.max_immediates}",
            )
        }

        // store pointer directly no copy
        self.ident_descs->push(Immediate::IdentData(data, len))

        var *nb = &self.ident_buckets[slot as usize]
        nb->hash = hash
        nb->idx  = idx
        ++self.ident_live

        return idx
    }

    // Unlocked on purpose: `idx` was handed out under `_ident_mu`
    // (or before the table was shared), ArenaList appends in place and keeps
    // every old descriptor table in its arena, so a concurrent push can grow
    // the list but never move or free slot `idx`. Same for get<T>.
    pub fn get_ident(self, idx: u32) -> string {
        var *d = self.ident_descs->get(idx as usize)
        return string::from_bytes_unchecked(
            unsafe ((unsafe (d->ptr as kairo::std::ConstPtr<c_char>) as unsafe *const u8) as *const u8),
            d->len as usize,
        )
    }

    /// NON-MUTATING identifier probe: index of `data` if already
    /// interned, else `u32::MAX`. Never inserts, never grows the
    /// table safe against a FROZEN table read by other threads.
    ///
    /// The cross-TU import boundary (SymbolTable::lookup_foreign) uses
    /// this: a spelling from the importing TU is probed against the
    /// SOURCE TU's frozen imm table. A miss means the name was never
    /// interned in the source and is therefore provably absent from
    /// its symbol tables no insert is warranted or permitted. Mirrors
    /// intern_ident's open-addressed probe exactly, minus every write.
    ///
    /// ### Parameters
    /// - `data`: raw UTF-8 bytes (need not be NUL-terminated).
    /// - `len`: byte length.
    /// - `hash`: folded 32-bit hash of those bytes (same hashing as intern).
    pub fn find_ident(self, data: unsafe *const u8, len: usize, hash: u32) -> u32 {
        var rlock = kairo::std::SharedLock(self._ident_mu)
        if self.ident_mask == 0 {
            return u32::MAX
        }

        var mask = self.ident_mask
        var slot = hash & mask

        while true {
            var *b = &self.ident_buckets[slot as usize]
            if b->idx == u32::MAX {
                return u32::MAX
            }

            if b->hash == hash && self._ident_eq(b->idx, data, len) {
                return b->idx
            }

            slot = slot + 1 & mask
        }
    }

    /// string-keyed convenience over find_ident (hashes for the caller).
    /// Returns `u32::MAX` on miss. NON-MUTATING.
    ///
    /// `string` is wchar-backed; identifiers were interned from UTF-8
    /// source bytes. Convert to a string (UTF-8) first, so the hash and
    /// byte-compare match what the lexer produced. This mirrors
    /// intern_ident_copy exactly, minus the synth_names store (a probe
    /// needs no persistent copy). Cold path (import boundary only).
    pub fn find_ident(self, const s: string) -> u32 {
        // Read s in place: a copy would be a heap allocation per probe.
        var unsafe *r = unsafe (s.data() as kairo::std::ConstPtr<u8>)
        var        l  = s.size()
        var        h  = compute_hash(r, l)
        return self.find_ident(r, l, (h as u32))
    }

    /// interns an identifier spelling that has no backing source buffer.
    ///
    /// copies the bytes into table-owned storage (`synth_names`),
    /// then interns through the normal path so synthesized and lexed
    /// spellings of the same identifier collapse to one index.
    /// Use for compiler-synthesized identifiers: PP builtins
    /// (unique_id!), gensym, sema-generated names.
    ///
    /// Hashing matches the lexer's incremental hash (compute_hash), so
    /// a synthesized `foo` and a lexed `foo` intern to the same slot.
    pub fn intern_ident_copy(self, const s: string) -> u32 {
        // Already interned (most calls: the import fold re-keys every name
        // it reaches): answer from the probe, skipping the copy into
        // synth_names and the write lock. Same index either way.
        {
            var unsafe *pr = unsafe (s.data() as kairo::std::ConstPtr<u8>)
            var        pl  = s.size()
            var hit = self.find_ident(pr, pl, (compute_hash(pr, pl) as u32))
            if hit != u32::MAX {
                return hit
            }
        }

        var stored: *string? = null
        {
            // Released before intern_ident, which takes it again.
            var wlock = kairo::std::LockGuard(self._ident_mu)
            if self.synth_names == &null {
                self.synth_names = unsafe (@create ArenaList<string>(64) as unsafe *ArenaList<string>)
            }

            stored = self.synth_names->push(s.copy())
        }

        var unsafe *r = unsafe (unwrap!(stored)->data() as kairo::std::ConstPtr<u8>)
        var        l  = stored->size()
        var        h  = compute_hash(r, l)
        return self.intern_ident(r, l, (h as u32))
    }

    /// creates a StringData slot whose text is table-owned (no backing
    /// source range).
    ///
    /// copies the bytes into `synth_names` (ArenaList never moves, so
    /// the raw pointer stays stable for the table's lifetime). Unlike
    /// intern_ident_copy this is not an interner: the string sheet is
    /// an append-only pool, one slot per occurrence, matching lexed
    /// string literals. Use for compiler-synthesized string text:
    /// stringify! over synthesized tokens, file!, diagnostics.
    ///
    /// The caller may additionally set `body` on the returned slot when
    /// the text also happens to be a contiguous source slice.
    pub fn intern_string_copy(self, const s: string) -> u32 {
        var wlock = kairo::std::LockGuard(self._ident_mu)
        if self.synth_names == &null {
            self.synth_names = unsafe (@create ArenaList<string>(64) as unsafe *ArenaList<string>)
        }

        var        idx   = self.create<Immediate::StringData>()
        var unsafe *data = self.get<Immediate::StringData>(idx)

        var *stored = self.synth_names->push(s.copy())
        data->owned_ptr   = unsafe (stored->data() as kairo::std::ConstPtr<u8>)
        data->owned_len   = (stored->size() as u32)
        data->prefix_kind = FlagSet<Immediate::TextPrefixKind, u8>()
        return idx
    }

    /// a StringData slot over raw BYTES the compiler minted: the
    /// decoded body of a lowered literal. Same storage and same
    /// contract as intern_string_copy; takes bytes because a `string`
    /// is wide and would re-encode anything past 0x7F.
    pub fn intern_bytes_copy(self, data: kairo::std::ConstPtr<u8>, len: usize) -> u32 {
        var wlock = kairo::std::LockGuard(self._ident_mu)
        if self.synth_bytes == &null {
            self.synth_bytes = unsafe (@create ArenaList<[u8]>(64) as unsafe *ArenaList<[u8]>)
        }

        var        idx   = self.create<Immediate::StringData>()
        var unsafe *slot = self.get<Immediate::StringData>(idx)

        // A trailing NUL keeps data() valid for an empty body.
        var bytes: [u8]
        bytes.reserve(len + 1)
        for var i: usize = 0; i < len; ++i {
            bytes.push(unsafe (data[i]) as u8)
        }

        bytes.push(0)
        var *stored = self.synth_bytes->push(bytes)

        slot->owned_ptr   = unsafe (unwrap!(stored->data()) as kairo::std::ConstPtr<u8>)
        slot->owned_len   = (len as u32)
        slot->prefix_kind = FlagSet<Immediate::TextPrefixKind, u8>()
        return idx
    }

    /// authoritative text of a string literal slot: owned bytes when
    /// present, otherwise the source slice behind `body`.
    pub fn string_text(self, idx: u32, sm: *SourceManager) -> string {
        var *d = self.string_literals->get(idx as usize)
        if d->owned_ptr != &null {
            return string::from_bytes_unchecked(
                unsafe ((unsafe (d->owned_ptr as kairo::std::ConstPtr<c_char>) as unsafe *const u8) as *const u8),
                d->owned_len as usize,
            )
        }

        return sm->get_text(d->body)
    }

    fn ident_bytes(self, idx: u32) -> kairo::std::ConstPtr<u8> {
        return self.ident_descs->get(idx as usize)->ptr
    }

    priv fn _ident_eq(self, idx: u32, data: unsafe *const u8, len: usize) -> bool {
        var *d = self.ident_descs->get(idx as usize)
        if (d->len as usize) != len {
            return false
        }

        for var i: usize = 0; i < len; ++i {
            if d->ptr[i] != data[i] {
                return false
            }
        }

        return true
    }

    /// byte length of an interned identifier.
    fn ident_len(self, idx: u32) -> usize {
        return self.ident_descs->get(idx as usize)->len as usize
    }

    /// number of unique identifiers interned for this file.
    fn ident_count(self) -> usize {
        return self.ident_descs->size()
    }

    /// seeds or doubles the bucket table and rehashes the live entries.
    ///
    /// Buckets carry their own hash, so rehashing never re-reads
    /// identifier bytes; it re-probes each occupied slot into the
    /// larger table. Descriptor indices (the values stored in `imm`) are
    /// unaffected; only the hash->index acceleration structure moves.
    priv fn _ident_grow(self) {
        var old_cap: u32 = 0
        if self.ident_mask != 0 {
            old_cap = self.ident_mask + 1
        }

        var new_cap: u32 = 256
        if old_cap != 0 {
            new_cap = old_cap << 1
        }

        var new_mask: u32 = new_cap - 1

        var fresh: [Immediate::InternBucket]
        fresh.reserve(new_cap as usize)
        for var i: usize = 0; i < (new_cap as usize); ++i {
            fresh.push(Immediate::InternBucket()) // default-constructed => empty
        }

        for var i: usize = 0; i < self.ident_buckets.size(); ++i {
            var ob_hash = self.ident_buckets[i].hash
            var ob_idx  = self.ident_buckets[i].idx
            if ob_idx == u32::MAX {
                continue
            }

            var slot = ob_hash & new_mask
            while fresh[slot as usize].idx != u32::MAX {
                slot = slot + 1 & new_mask
            }

            fresh[slot as usize].hash = ob_hash
            fresh[slot as usize].idx  = ob_idx
        }

        self.ident_buckets = fresh
        self.ident_mask    = new_mask
    }

    fn destroy(self) {
        if self.int_literals != &null {
            @destroy unsafe (self.int_literals as *ArenaList<Immediate::IntData>)
            self.int_literals = &null
        }

        if self.float_literals != &null {
            @destroy unsafe (self.float_literals as *ArenaList<Immediate::FloatData>)
            self.float_literals = &null
        }

        if self.macro_expansions != &null {
            @destroy unsafe (self.macro_expansions as *ArenaList<Immediate::MacroExpansionInfo>)
            self.macro_expansions = &null
        }

        if self.string_literals != &null {
            @destroy unsafe (self.string_literals as *ArenaList<Immediate::StringData>)
            self.string_literals = &null
        }

        if self.char_literals != &null {
            @destroy unsafe (self.char_literals as *ArenaList<Immediate::CharData>)
            self.char_literals = &null
        }

        if self.ident_descs != &null {
            @destroy unsafe (self.ident_descs as *ArenaList<Immediate::IdentData>)
            self.ident_descs = &null
        }

        if self.synth_names != &null {
            @destroy unsafe (self.synth_names as *ArenaList<string>)
            self.synth_names = &null
        }

        kairo::Logger::debug(
            kairo::Logger::Stage::Lexer,
            "ImmediateTable::destroy(): destroyed all immediate literals and macro expansions",
        )
    }

    fn op finally (self) {
        self.destroy()
    }

    fn wait_for_evaluation(self) {
        kairo::std::sleep_while(
            fn () -> bool {
                return self._evaluating.load(kairo::std::MemoryOrder::acquire) != 0
            },
        )
    }
}

/// the segment after `seg` in its chain of adjacent literals, or
/// null at the end of the chain or with no table.
///
/// ### Parameters
/// - `tbl`: the table that holds `seg`: for a literal from an imported
///   macro's body that is the defining file's, not the file being
///   compiled.
pub fn next_string_segment(tbl: *ImmediateTable?,
                           seg: unsafe *Immediate::StringData) -> unsafe *Immediate::StringData {
    if seg == &null || tbl == &null || seg->next == u32::MAX {
        return &null
    }

    return tbl->get<Immediate::StringData>(seg->next)
}

/// appends the tokens in the f-string holes of the string literal `lit` to
/// `out`, in order: every segment of its chain, and the holes of a string
/// inside a hole after that string's own token.
///
/// ### Parameters
/// - `tbl`: the table that holds `lit`'s chain (see next_string_segment)
pub fn string_hole_tokens(tbl: *ImmediateTable, lit: Token, out: *[Token]) {
    var unsafe *seg = tbl->get<Immediate::StringData>(lit.imm)
    while seg != &null {
        for var h: usize = 0; h < seg->exprs.size(); ++h {
            var *hole = seg->exprs[h].0
            for var i: usize = 0; !is_null_addr(hole) && i < hole->size(); ++i {
                var t = *hole->get(i)
                out->push(t)
                if t.kind == TokenKind::LitString {
                    string_hole_tokens(tbl, t, out)
                }
            }
        }

        seg = next_string_segment(tbl, seg)
    }
}

/// appends the decoded bytes of the string literal whose first
/// segment is `head` to `out`: every segment of the chain, in
/// order.
///
/// A segment with owned text (stringify!, file!) is already
/// decoded and is copied; any other segment is its body, decoded
/// per its own Raw and Bytes prefix. Reads only: the chain, and the table,
/// are left as they are. False when a segment does not decode
/// (see decode_escapes); `out` then holds the bytes before it.
///
/// ### Parameters
/// - `tbl`: the table that holds the chain (see next_string_segment);
///   null reads `head` alone.
pub fn string_chain_bytes(tbl:  *ImmediateTable,
                          sm:   *SourceManager,
                          head: unsafe *Immediate::StringData,
                          out:  *[u8]) -> bool {
    var unsafe *seg = head
    while seg != &null {
        if seg->has_owned_text() {
            for var i: usize = 0; i < (seg->owned_len as usize); ++i {
                out->push(seg->owned_ptr[i])
            }
        } else if seg->body.is_valid() {
            var view = sm->get_view(seg->body)
            if !Immediate::decode_escapes(
                view.data(),
                view.size(),
                seg->prefix_kind.has(Immediate::TextPrefixKind::Raw),
                seg->prefix_kind.has(Immediate::TextPrefixKind::Bytes),
                out,
            ) {
                return false
            }
        }

        seg = next_string_segment(tbl, seg)
    }

    return true
}
