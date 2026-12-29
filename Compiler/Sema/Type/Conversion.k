/// --- The Kairo Project ----------------------- Sema/Type/Conversion.k --- ///
///
/// THE conversion relation. One concept in the whole language:
/// classify(S, T) over primitives per the Primitive Conversion
/// Lattice, plus the non-primitive implicit forms (`T -> T?`,
/// `*Derived -> *Base`, `*T -> *const T`, `! -> anything`).
///
///   \detail
///     Two ranks only, and no ordering inside rank 2 (lattice §7): Exact is
///     I, Converted is everything W-shaped. `-fno-implicit-conv` demotes W to
///     E here and nowhere else, which is what makes the flag a strict subset:
///     it can remove a candidate, never reorder two.
///
///     Qualifiers. A canonical carries its cv (CanonicalTypes.k), and this
///     relation reads them in exactly two places. At the TOP level of a value
///     they are not part of the conversion at all: reading a `const i32`
///     yields an `i32` ([conv.lval]) and initializing a `const i32` from an
///     `i32` is copy-initialization, so both are Exact and implicit() strips
///     them before anything else looks. UNDER a pointer they are: `*i32 ->
///     *const i32` is the qualification conversion ([conv.qual]), Converted;
///     `*const i32 -> *i32` is nothing. Reference binding sees the referee's
///     cv as C++ does: a plain `T&` takes no const lvalue.
///
///     The primitive relation is rule-based here (R1-R5, §4). The lattice doc
///     asks for a table-generated `classify` with property tests; that is a
///     tooling follow-up and the rules below are the table's oracle until
///     then. Every ordered pair returns exactly one class; there is no
///     `default` fallthrough that could hide a missing cell.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Types.hh" // sref
ffi "c++" import "llvm/ADT/APFloat.h"
ffi "c++" import "vector"

import AST::ASTSupport::FrozenList
import AST::AttrFacts::AttrFacts
import AST::Context::ASTContext::ASTContext
import AST::Context::SymbolTable::DeclName
import AST::DeclFacts::{
    decl_extension_of,
    decl_is_imported,
    decl_requires_clause,
    decl_takes_no_args,
    never_raw_fn,
}
import AST::ExprFacts::{
    callee_decl,
    reads_noexcept_fn,
    runtime_array_of,
    strip_unsafe,
    value_arms_of,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    AssocType,
    BuiltinKind,
    LaneQueryType,
    QUAL_CONST,
    QualifiedType,
    RecordType,
    builtin_info,
    canon_has_atomic,
    canon_has_const,
    canon_quals,
    canon_unqual,
    float_precision,
    float_widens_exactly,
    is_c_character,
    quals_fit,
    self_quals,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    FunctionDecl,
    InterfaceDecl,
}
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::{
    NamedIdentExpr,
    NullLiteralExpr,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    NullableType,
    PointerType,
}
import AST::OperatorFacts::OperatorFacts
import AST::ParamMode::ParamMode
import Native::Shims::read_float_text
import Sema::Check::Conformance::ConformanceChecking
import Sema::Check::FloatFold::float_zero
import Sema::Foreign::ForeignInstantiate::ForeignInstantiate
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Sema::Type::Substitution::{
    Substitution,
    unified_through,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::Ascii::{
    hex_value,
    is_digit,
    is_hex_digit,
}
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Token::TokenKind::TokenKind

/// Lattice §1. The class of an ordered primitive pair.
pub enum ConvClass derives u8 {
    I = 0, ///< identity.
    W,     ///< implicit: value-preserving, target-independent.
    E,     ///< explicit: `as` required.
    U,     ///< `as` inside an unsafe context.
    X,     ///< no cast exists.
}

/// What a call site / assignment gets from an implicit sequence.
pub enum ImplicitRank derives u8 {
    Exact = 0,
    Converted,
    None,
}

/// How an argument's VALUE type relates to a reference parameter's
/// referee, before its value category is consulted (ref_binding).
pub enum RefRel derives u8 {
    None = 0, ///< binds at no category.
    Same,     ///< the referee itself.
    Derived,  ///< a class derived from the referee: binds the base subobject.
    Converts, ///< converts implicitly: binding goes through a temporary.
}

/// Where a literal with number text `text` (FloatData::number_text, or
/// IntData::float_text for an integer) lands once rounded to the float `bk`.
/// Only the formats APFloat has: f256 / f512, non-floats and text APFloat
/// does not read are Finite, left to the code that spells them.
pub enum LiteralRound derives u8 {
    Finite = 0, ///< its own value or the nearest one (0.1), nonzero unless written 0.
    Zero,       ///< a nonzero literal below the format's least magnitude: 0.
    Overflow,   ///< an infinity, or E4M3's saturation (APFloat's NaN there).
}

/// Rounds `text` once to nearest even at `bk`, as the backend rounds the
/// literal, and says where it landed.
pub fn round_literal_at(const text: string, bk: BuiltinKind) -> LiteralRound {
    var ok = false
    var v  = float_zero(bk, &ok)
    if !ok {
        return LiteralRound::Finite
    }

    var st = read_float_text(&v, kairo::sref(text))
    if st < 0 {
        return LiteralRound::Finite
    }

    var bits = st as u32
    if (bits & (llvm::APFloat::opOverflow as u32)) != 0 {
        return LiteralRound::Overflow
    }

    // A literal written as 0 is exact; only a nonzero one is inexact at 0.
    return if (bits & (llvm::APFloat::opInexact as u32)) != 0 && v.isZero() => LiteralRound::Zero
           else => LiteralRound::Finite
}

/// Can a literal whose number text is `text` (FloatData::number_text, or
/// IntData::float_text for an integer) take the float `bk`: is it finite once
/// rounded to it? Only IEEE overflow fails. Text APFloat does not read is
/// left to the code that spells it.
///
/// `strict` false is the typer's rule: an f8 literal's overflow is defined
/// (E4M3 saturates to 448, E5M2 is inf) and f256 / f512 literals are not
/// range-checked, so those always fit. `strict` true is overload ranking's:
/// an f8 fits only inside its finite range and f256 only inside binary256's,
/// or an f8 / f256 overload would outrank one whose float holds the value.
pub fn literal_fits_float(const text: string, bk: BuiltinKind, strict: bool) -> bool {
    if !strict && (bk == BuiltinKind::F8E4M3 || bk == BuiltinKind::F8E5M2) {
        return true
    }

    if bk == BuiltinKind::F256 {
        return !strict || literal_fits_f256(text)
    }

    return round_literal_at(text, bk) != LiteralRound::Overflow
}

/// f256 is binary256: a 237-bit significand (236 fraction bits) and emax
/// 262143. The least value that rounds to an infinity there is
/// (2 - 2^-237) * 2^262143, about 1.611e78913.
eval F256_EMAX:      i64 = 262143
eval F256_FRAC_BITS: i64 = 236
eval F256_LIMIT_E10: i64 = 78913

/// The exponent starting at `text[i]` (just past the `e` / `p`): an optional
/// sign and decimal digits, saturated far past any float's range so a long
/// exponent cannot wrap.
fn literal_exponent(const text: string, i: usize) -> i64 {
    var neg = false
    var j   = i
    if j < text.size() && (text.data()[j] == ('+' as u8) || text.data()[j] == ('-' as u8)) {
        neg = text.data()[j] == ('-' as u8)
        ++j
    }

    var v: i64 = 0
    while j < text.size() {
        var c = text.data()[j]
        if !is_digit(c) {
            break
        }

        if v < 1000000000000 {
            v = v * 10 + ((c - ('0' as u8)) as i64)
        }

        ++j
    }

    return if neg => -v else => v
}

/// A hex number text (`0x<digits>[.<digits>]p<exp>`) at f256: past emax it
/// overflows; at emax it rounds to an infinity only when its 236 fraction
/// bits are all 1 and the bit after them is 1 (half an ulp of the max or
/// more, and a tie goes to the even infinity).
fn hex_literal_fits_f256(const text: string) -> bool {
    var int_digits:  i64 = 0
    var frac_digits: i64 = 0
    var point            = false
    var exp:         i64 = 0
    var seen             = false
    var lead_frac        = false ///< the leading 1 bit is after the point.
    var lead_digit:  i64 = 0     ///< its digit's index, in its part.
    var lead_bit:    i64 = 0     ///< its place in that digit, 3 the top.
    var after:       i64 = 0     ///< bits read after the leading one.
    var all_ones         = true  ///< every fraction bit read so far is 1.
    var round_bit        = false ///< the bit after the 236 fraction bits.
    for var i: usize = 2; i < text.size(); ++i {
        var c = text.data()[i]
        if c == ('.' as u8) {
            point = true
            continue
        }

        if c == ('p' as u8) || c == ('P' as u8) {
            exp = literal_exponent(text, i + 1)
            break
        }

        if !is_hex_digit(c) {
            return true
        }

        var d = hex_value(c) as i32

        for var b: i32 = 3; b >= 0; --b {
            var bit = ((d >> b) & 1) != 0
            if !seen {
                if bit {
                    seen       = true
                    lead_frac  = point
                    lead_digit = if (point) => (frac_digits) else => int_digits
                    lead_bit   = b
                }
            } else if after < F256_FRAC_BITS {
                ++after
                all_ones = all_ones && bit
            } else if after == F256_FRAC_BITS {
                ++after
                round_bit = bit
            }
        }

        if point {
            ++frac_digits
        } else {
            ++int_digits
        }
    }

    if !seen {
        return true
    }

    // The leading bit's power of two, counted from the point.
    var place: i64 = if (lead_frac) => (-4 * (lead_digit + 1))
                     else => 4 * (int_digits - 1 - lead_digit)
    var top = exp + lead_bit + place
    if top != F256_EMAX {
        return top < F256_EMAX
    }

    return !(all_ones && after > F256_FRAC_BITS && round_bit)
}

/// Is the literal with number text `text` (FloatData::number_text) finite
/// once rounded to f256? No APFloat format has f256's range, so the text is
/// read here. A decimal literal is compared by its power of ten, then by its
/// leading digits against those of the overflow bound; one matching all 80
/// of them counts as overflowing (it then takes f512, which holds it). Text
/// that is no number counts as fitting, as literal_fits_float has it.
fn literal_fits_f256(const text: string) -> bool {
    if text.size() >= 2
        && text.data()[0] == ('0' as u8)
        && (text.data()[1] == ('x' as u8) || text.data()[1] == ('X' as u8)) {
        return hex_literal_fits_f256(text)
    }

    var digits           = ""
    var before:      i64 = 0     ///< significant digits before the point.
    var zeros_after: i64 = 0     ///< zeros after the point before the first digit.
    var point            = false
    var exp:         i64 = 0
    for var i: usize = 0; i < text.size(); ++i {
        var c = text.data()[i]
        if c == ('.' as u8) {
            point = true
            continue
        }

        if c == ('e' as u8) || c == ('E' as u8) {
            exp = literal_exponent(text, i + 1)
            break
        }

        if !is_digit(c) {
            return true
        }

        if digits.size() == 0 && c == ('0' as u8) {
            if point {
                ++zeros_after
            }

            continue
        }

        if !point {
            ++before
        }

        digits.push(c)
    }

    if digits.size() == 0 {
        return true
    }

    var e10 = exp + (if (before > 0) => (before - 1) else => -(zeros_after + 1))
    if e10 != F256_LIMIT_E10 {
        return e10 < F256_LIMIT_E10
    }

    // The bound's leading digits: (2^238 - 1) * 2^261906 in decimal.
    var limit = "16113257174857604736195721184520050106440238745496695174763712504960718306344411"
    for var i: usize = 0; i < limit.size(); ++i {
        var d = if (i < digits.size()) => (digits.data()[i]) else => ('0' as u8)
        var t = limit.data()[i]
        if d != t {
            return d < t
        }
    }

    return false
}

/// The float an untyped float literal with number text `text` takes where no
/// float type is expected (primitives.mdx, Floating-Point): f64 when it fits,
/// else the first of f80, f128 (each only where `ctx`'s target has it), f256
/// and f512 that holds it. f128's range is a hair wider than f80's, so a
/// literal just past f80's max takes f128 where the target has it. Past f512
/// nothing holds it; it stays f512, whose literals are not range-checked. A
/// null `ctx` has no target facts: f80 and f128 both count.
pub fn untyped_float_kind(ctx: *ASTContext?, const text: string) -> BuiltinKind {
    if literal_fits_float(text, BuiltinKind::F64, false) {
        return BuiltinKind::F64
    }

    var has_80  = true
    var has_128 = true
    if ctx != &null {
        has_80  = ctx->target_has_f80()
        has_128 = ctx->target_has_f128()
    }

    if has_80 && literal_fits_float(text, BuiltinKind::F80, false) {
        return BuiltinKind::F80
    }

    if has_128 && literal_fits_float(text, BuiltinKind::F128, false) {
        return BuiltinKind::F128
    }

    return if literal_fits_float(text, BuiltinKind::F256, true) => (BuiltinKind::F256)
           else => BuiltinKind::F512
}

/// The N of a suffix spelled `<lead>N` (`lead` or `up`, then N, all
/// decimal digits), or 0 when `sfx` is not one.
pub fn suffix_width(const sfx: string, lead: u8, up: u8) -> u32 {
    if sfx.size() < 2 {
        return 0
    }

    var c0 = sfx.data()[0]
    if c0 != lead && c0 != up {
        return 0
    }

    var w: u32 = 0
    for var i: usize = 1; i < sfx.size(); ++i {
        var c = sfx.data()[i]
        if c < ('0' as u8) || c > ('9' as u8) {
            return 0
        }

        w = w * 10 + ((c - ('0' as u8)) as u32)
        if w > 65535 {
            return 0
        }
    }

    return w
}

/// `iN`, or `uN`; COUNT for a width Kairo has no integer of.
pub fn int_of_width(bits: u32, unsigned_: bool) -> BuiltinKind {
    match bits {
        case 8 {
            return if (unsigned_) => (BuiltinKind::U8) else => BuiltinKind::I8
        } case 16 {
            return if (unsigned_) => (BuiltinKind::U16) else => BuiltinKind::I16
        } case 32 {
            return if (unsigned_) => (BuiltinKind::U32) else => BuiltinKind::I32
        } case 64 {
            return if (unsigned_) => (BuiltinKind::U64) else => BuiltinKind::I64
        } case 128 {
            return if (unsigned_) => (BuiltinKind::U128) else => BuiltinKind::I128
        } case 256 {
            return if (unsigned_) => (BuiltinKind::U256) else => BuiltinKind::I256
        } case 512 {
            return if (unsigned_) => (BuiltinKind::U512) else => BuiltinKind::I512
        } default {
            return BuiltinKind::COUNT
        }
    }
}

pub fn float_of_width(bits: u32) -> BuiltinKind {
    match bits {
        case 16 {
            return BuiltinKind::F16
        } case 32 {
            return BuiltinKind::F32
        } case 64 {
            return BuiltinKind::F64
        } case 80 {
            return BuiltinKind::F80
        } case 128 {
            return BuiltinKind::F128
        } case 256 {
            return BuiltinKind::F256
        } case 512 {
            return BuiltinKind::F512
        } default {
            return BuiltinKind::COUNT
        }
    }
}

/// `fN` for a float width Kairo has, or `bf16`; COUNT for anything else.
pub fn float_suffix_kind(const sfx: string) -> BuiltinKind {
    if sfx == "bf16" || sfx == "BF16" {
        return BuiltinKind::BF16
    }

    var w = suffix_width(sfx, 'f' as u8, ('F' as u8))
    if w == 0 {
        return BuiltinKind::COUNT
    }

    return float_of_width(w)
}

/// The integer an untyped integer literal takes where no type is expected
/// (primitives.mdx §5 rule 2): i32 when it fits, else the first of i64 and
/// i128 that holds it. COUNT when none does. Arguments as literal_fits_int.
pub fn untyped_int_kind(lo:       u64,
                        hi:       u64,
                        big:      bool,
                        negative: bool,
                        ptr_bits: usize,
                        big_bits: u32) -> BuiltinKind {
    var order: [BuiltinKind]
    order.push(BuiltinKind::I32)
    order.push(BuiltinKind::I64)
    order.push(BuiltinKind::I128)
    for var i: usize = 0; i < order.size(); ++i {
        if literal_fits_int(lo, hi, big, negative, order[i], ptr_bits, big_bits) {
            return order[i]
        }
    }

    return BuiltinKind::COUNT
}

/// Can an untyped integer literal of the given magnitude take builtin `bk`?
/// `negative` is the unary-minus fold; the magnitude then may reach 2^(bits-1).
pub fn literal_fits_int(lo:       u64,
                        hi:       u64,
                        big:      bool,
                        negative: bool,
                        bk:       BuiltinKind,
                        ptr_bits: usize,
                        big_bits: u32 = 0) -> bool {
    // C's `char` is no integer, but takes a literal where both of its
    // possible signednesses agree: 0..=127.
    if bk == BuiltinKind::CChar {
        return !negative && !big && hi == 0 && lo <= 127
    }

    // wchar_t is signed 32 bits on x86 Linux, unsigned 32 on AArch64 Linux
    // and unsigned 16 on Windows: 0..=0xFFFF fits all three. char16_t and
    // char8_t are unsigned everywhere, so their whole range fits.
    if bk == BuiltinKind::CWChar || bk == BuiltinKind::CChar16 {
        return !negative && !big && hi == 0 && lo <= 0xFFFF
    }

    // byte is no integer (every conversion to or from one is explicit), but
    // it is exactly eight unsigned bits, so a literal that fits them is
    // unambiguous: `var b: byte = 0xFF`.
    if bk == BuiltinKind::CChar8 || bk == BuiltinKind::Byte {
        return !negative && !big && hi == 0 && lo <= 0xFF
    }

    // Kairo's `char` is a Unicode scalar value: surrogates and anything above
    // 0x10FFFF never exist as a char, so a literal outside that set must not
    // be typed as one.
    if bk == BuiltinKind::Char {
        if negative || big || hi != 0 {
            return false
        }

        return lo <= 0xD7FF || lo >= 0xE000 && lo <= 0x10FFFF
    }

    if !builtin_info(bk)->is_integer() {
        return false
    }

    if big {
        // Wider than 128 bits: lo/hi hold only the low half, so the verdict
        // comes from the magnitude's width. A literal whose width is unknown
        // (big_bits == 0) fits nothing, as before.
        var wide = builtin_info(bk)->bits
        if big_bits == 0 || wide <= 128 {
            return false
        }

        if negative && !builtin_info(bk)->is_signed() {
            return false
        }

        var width = (big_bits & 0x7FFFFFFF) as usize
        var pow2  = (big_bits & 0x80000000) != 0
        if !builtin_info(bk)->is_signed() {
            return width <= wide
        }

        // signed: |v| < 2^(wide-1), or exactly 2^(wide-1) when negative.
        if width < wide {
            return true
        }

        return negative && width == wide && pow2
    }

    var bits = builtin_info(bk)->bits
    if bits == 0 {
        bits = ptr_bits
    }

    var is_signed = builtin_info(bk)->is_signed()
    if negative && !is_signed {
        return false
    }

    // magnitude limit as a 128-bit number. Every shift below is done on a
    // u64 ONE: a bare `1` is an i32, and `1 << 63` on one is undefined
    // behaviour, not a large number.
    var one: u64 = 1
    if bits >= 128 {
        // anything that fit in 128 bits is fine, except the signed top bit.
        if !is_signed {
            return true
        }

        if bits > 128 {
            return true
        }

        if negative {
            return hi < one << 63 || hi == one << 63 && lo == 0
        }

        return hi < one << 63
    }

    if hi != 0 {
        return false
    }

    var limit_bits = if (is_signed) => (bits - 1) else => bits
    if limit_bits >= 64 {
        return true
    }

    var limit: u64 = one << limit_bits // exclusive for non-negative
    if negative {
        return lo <= limit
    }

    return lo < limit
}

pub class Conversion {
    pub var sc: *SemaContext = unset_ptr<SemaContext>()
    pub var tu: TypeUtil
    /// For the user rung's `op as` lookup only. An `op as` may be a member
    /// or an extension member, so the lookup yields both, plus the bases'.
    priv var _ml: MemberLookup

    fn Conversion(self) { }

    fn Conversion(self, sc: *SemaContext) {
        self.sc  = sc
        self.tu  = TypeUtil(sc)
        self._ml = MemberLookup(sc)
    }

    /// `-fno-implicit-conv` is the user's dialect choice for their own
    /// files; Lib/builtin is written against the default lattice and is not
    /// held to it, or a user flag would print the library's errors and spend
    /// the error cap on them. Std is held to the same fixed mode:
    /// SemaContext::in_library covers builtin and std.
    fn implicit_enabled(self) -> bool {
        var *sc = self.sc
        if sc->in_library() {
            return true
        }

        return sc->opts.on(sc->opts.implicit_conv, true)
    }

    /// # primitive lattice

    fn classify(self, s: BuiltinKind, t: BuiltinKind) -> ConvClass {
        if s == t {
            return ConvClass::I
        }

        if s == BuiltinKind::Void || t == BuiltinKind::Void {
            return ConvClass::X
        }

        if s == BuiltinKind::Never {
            return ConvClass::W
        }

        if t == BuiltinKind::Never {
            return ConvClass::X
        }

        var si = builtin_info(s)->is_integer()
        var ti = builtin_info(t)->is_integer()
        var sf = builtin_info(s)->is_float()
        var tf = builtin_info(t)->is_float()

        if si && ti {
            return self._int_int(s, t)
        }

        if si && tf {
            return self._int_float(s, t)
        }

        if sf && ti {
            return ConvClass::E
        }

        if sf && tf {
            return self._float_float(s, t)
        }

        // non-numeric primitives: §4.
        if s == BuiltinKind::Bool {
            return if (ti) => (ConvClass::E) else => ConvClass::X
        }

        if t == BuiltinKind::Bool {
            return if (si) => (ConvClass::E) else => ConvClass::X
        }

        // `char` is a 32-bit Unicode scalar: it converts implicitly to and from an
        // integer only when the TARGET is equal or wider, and never to or from
        // the pointer-sized ones (target-dependent width, section 4). Signed
        // 32-bit and narrower stay explicit.
        if s == BuiltinKind::Char {
            return if (ti) => self._char_to_int(t) else => ConvClass::X
        }

        if t == BuiltinKind::Char {
            return if (si) => self._int_to_char(s) else => ConvClass::X
        }

        if s == BuiltinKind::Byte {
            return if (ti) => (ConvClass::E) else => ConvClass::X
        }

        if t == BuiltinKind::Byte {
            return if (si) => (ConvClass::E) else => ConvClass::X
        }

        // C's `char`: explicit to and from every integer, never implicit:
        // its signedness is the target's, so no widening is portable. The
        // same for wchar_t (width and signedness the target's) and, to keep
        // the four C character types one rule, char16_t and char8_t. Between
        // two of them, as between a character and a float, nothing.
        if is_c_character(s) {
            return if (ti) => (ConvClass::E) else => ConvClass::X
        }

        if is_c_character(t) {
            return if (si) => (ConvClass::E) else => ConvClass::X
        }

        return ConvClass::X
    }

    priv fn _is_ptr_int(self, b: BuiltinKind) -> bool {
        return b == BuiltinKind::USize || b == BuiltinKind::ISize
    }

    priv fn _char_to_int(self, t: BuiltinKind) -> ConvClass {
        if self._is_ptr_int(t) {
            return ConvClass::E
        }

        var tb = builtin_info(t)->bits
        var ts = builtin_info(t)->is_signed()
        if !ts { // u32, u64, u128...
            return if (tb >= 32) => (ConvClass::W) else => ConvClass::E
        }

        return if (tb > 32) => (ConvClass::W) else => ConvClass::E // i64, i128...: strictly wider
    }

    priv fn _int_to_char(self, s: BuiltinKind) -> ConvClass {
        if self._is_ptr_int(s) {
            return ConvClass::E
        }

        if builtin_info(s)->is_signed() {
            return ConvClass::E
        }

        return if (builtin_info(s)->bits <= 32) => (ConvClass::W) else => ConvClass::E // u8, u16, u32
    }

    priv fn _int_int(self, s: BuiltinKind, t: BuiltinKind) -> ConvClass {
        if self._is_ptr_int(s) || self._is_ptr_int(t) { // §4
            return ConvClass::E
        }

        var sb = builtin_info(s)->bits
        var tb = builtin_info(t)->bits
        if sb > 64 || tb > 64 { // R5
            return ConvClass::E
        }

        var ss = builtin_info(s)->is_signed()
        var ts = builtin_info(t)->is_signed()
        if !ss && !ts { // R1
            return if (tb > sb) => (ConvClass::W) else => ConvClass::E
        }

        if ss && ts { // R1
            return if (tb > sb) => (ConvClass::W) else => ConvClass::E
        }

        if !ss && ts { // R2 uN->iM
            return if (tb > sb) => (ConvClass::W) else => ConvClass::E
        }

        return ConvClass::E // R2 iN->uM never
    }

    /// Whether `f` is a float an implicit widening may produce (R5): the
    /// formats of at most 64 value bits. f80 exists on some targets only,
    /// and f128 and wider are library arithmetic, so a conversion into one
    /// is always written.
    priv fn _float_w_target(self, f: BuiltinKind) -> bool {
        var bi = builtin_info(f)
        return bi->is_float() && bi->bits <= 64
    }

    /// The precision of the W target `f` in bits (its stored mantissa and
    /// the implicit leading bit); 0 for a float that is no W target.
    priv fn _mantissa(self, f: BuiltinKind) -> usize {
        if !self._float_w_target(f) {
            return 0
        }

        return float_precision(&builtin_info(f)->fp)
    }

    priv fn _int_float(self, s: BuiltinKind, t: BuiltinKind) -> ConvClass {
        if self._is_ptr_int(s) {
            return ConvClass::E
        }

        var sb = builtin_info(s)->bits
        if sb > 64 {
            return ConvClass::E
        }

        var m = self._mantissa(t)
        if m == 0 {
            return ConvClass::E
        }

        return if (sb <= m) => (ConvClass::W) else => ConvClass::E // R3
    }

    /// R4, read off the float table: S widens into T when every value of S
    /// is a value of T (float_widens_exactly: T has at least S's exponent
    /// and mantissa bits, and an infinity when S has one) and T is a W
    /// target (R5). f16 and bf16 are 16 bits each and neither holds the
    /// other, so width never decides this.
    priv fn _float_float(self, s: BuiltinKind, t: BuiltinKind) -> ConvClass {
        if s == t || !self._float_w_target(t) {
            return ConvClass::E
        }

        if float_widens_exactly(&builtin_info(s)->fp, &builtin_info(t)->fp) {
            return ConvClass::W
        }

        return ConvClass::E
    }

    /// # the ABI boundary rung

    /// Integer widening INTO a C/C++ signature. Asked only for an argument
    /// to an imported callee, after implicit() said None.
    ///
    /// §4 keeps the pointer-sized integers out of W because `usize -> u64`
    /// would compile on x86_64 and fail on wasm32. This rung keeps that
    /// property across 32- and 64-bit targets: a pointer-sized integer is the
    /// RANGE of widths it has over them, [32, 64], a fixed-width one is
    /// [N, N], and S -> D widens only when the widest S fits the narrowest D.
    /// What one of those triples accepts, all of them accept. A 16-bit
    /// target lowers the floor to its own width (_min_width): `u32 -> usize`
    /// would narrow there, so it is refused there, and only there.
    ///
    /// Never narrowing: same signedness needs max(S) <= min(D), unsigned to
    /// signed needs it strict, signed to unsigned never. Pairs of
    /// fixed-width types are the lattice's alone, and wide (R5), float and
    /// non-numeric types never take this rung.
    ///
    /// `size_t`/`ptrdiff_t` already arrive as usize/isize (the importer
    /// reads the typedef off the sugar); a bare `unsigned long` stays u64 by
    /// design and is judged as one.
    fn abi_widen(self, from: *Type?, to: *Type?) -> ImplicitRank {
        if from == &null || to == &null {
            return ImplicitRank::None
        }

        var fk = self.tu.kind_of(canon_unqual(self.tu.as_value(from)))
        var tk = self.tu.kind_of(canon_unqual(self.tu.as_value(to)))
        if fk == BuiltinKind::COUNT || tk == BuiltinKind::COUNT {
            return ImplicitRank::None
        }

        if !builtin_info(fk)->is_integer() || !builtin_info(tk)->is_integer() {
            return ImplicitRank::None
        }

        if !self._is_ptr_int(fk) && !self._is_ptr_int(tk) {
            return ImplicitRank::None
        }

        if !self.implicit_enabled() {
            return ImplicitRank::None
        }

        var s_max = self._max_width(fk)
        var d_min = self._min_width(tk)
        if s_max > 64 || self._max_width(tk) > 64 { // R5
            return ImplicitRank::None
        }

        var ss = builtin_info(fk)->is_signed()
        var ts = builtin_info(tk)->is_signed()
        if ss == ts {
            return if (s_max <= d_min) => (ImplicitRank::Converted) else => ImplicitRank::None
        }

        if !ss && ts {
            return if (s_max < d_min) => (ImplicitRank::Converted) else => ImplicitRank::None
        }

        return ImplicitRank::None // iN -> uM never
    }

    /// `from` to `to` is a C++ promotion ([conv.prom], [conv.fpprom]) among
    /// the builtin types Kairo converts implicitly: an integer narrower than
    /// `int` to `int`, `char32_t` to `unsigned int`, `float` to `double`.
    /// `int` is i32, as an untyped literal's C type is
    /// (OverloadResolution::_ilit_code). Whether `to` is spelled as another
    /// C type of its width only the parameter knows.
    fn cxx_promotes(self, from: *Type?, to: *Type?) -> bool {
        var fk = self.tu.kind_of(from)
        var tk = self.tu.kind_of(to)
        if fk == BuiltinKind::COUNT || self._is_ptr_int(fk) {
            return false
        }

        if tk == BuiltinKind::F64 {
            return fk == BuiltinKind::F32
        }

        if tk == BuiltinKind::U32 {
            return fk == BuiltinKind::Char
        }

        return tk == BuiltinKind::I32
            && builtin_info(fk)->is_integer()
            && builtin_info(fk)->bits < 32
    }

    /// The narrowest a builtin integer is taken to be: its own width when
    /// fixed. Pointer-sized, 32 (the narrowest 32/64-bit target, so those
    /// all agree), unless THIS target is narrower still, which is the one
    /// place the width is read: a 16-bit `usize` must not take a `u32`.
    priv fn _min_width(self, b: BuiltinKind) -> usize {
        if !self._is_ptr_int(b) {
            return builtin_info(b)->bits
        }

        var pb = unwrap!(self.tu.builtin(BuiltinKind::USize))->size_bits as usize
        return if (pb != 0 && pb < 32) => (pb) else => 32
    }

    /// The widest a builtin integer is on any supported target.
    priv fn _max_width(self, b: BuiltinKind) -> usize {
        return if (self._is_ptr_int(b)) => (64) else => builtin_info(b)->bits
    }

    /// # the implicit sequence

    /// The tuple type `to` names, for a tuple literal of `arity` elements
    /// to convert into: its value, nullable stripped, canonical. Null for
    /// anything else.
    fn tuple_literal_target(self, to: *Type?, arity: usize) -> *Type? {
        if to == &null {
            return &null
        }

        var *tt? = canon_unqual(
            self.tu.strip_nullable(canon_unqual(self.tu.as_value(to))),
        )

        if tt == &null || !self.tu.is_tuple(tt) || self.tu.tuple_arity(tt) != arity {
            return &null
        }

        return tt
    }

    /// `e` is a tuple literal whose every element converts implicitly to
    /// the element of `to` at the same place (a nested literal by the same
    /// rule). Silent: nothing is diagnosed or rewritten.
    fn tuple_literal_fits(self, e: *Expr?, to: *Type?) -> bool {
        var *lit? = dyn_cast_if_present<Expressions::TupleLiteralExpr>(
            self.tu.strip_parens(e),
        )

        if lit == &null || lit->is_poisoned() {
            return false
        }

        var *tt? = self.tuple_literal_target(to, lit->elements.size())
        if tt == &null {
            return false
        }

        var elems = self.tu.tuple_elems(tt)
        for var i: usize = 0; i < lit->elements.size(); ++i {
            var *el = lit->elements[i]
            if is_null_addr(el) || el->is_poisoned() || el->type_ == &null {
                return false
            }

            if self.implicit(el->type_, elems[i]) == ImplicitRank::None
                && self.noexcept_value(el, el->type_, elems[i]) == ImplicitRank::None
                && !self.tuple_literal_fits(el, elems[i]) {
                return false
            }
        }

        return true
    }

    /// Rank of `from` -> `to` as an implicit conversion. Both canonical.
    fn implicit(self, from: *Type?, to: *Type?) -> ImplicitRank {
        return self._seq(self.unified(from), self.unified(to), true)
    }

    /// `e` names a function without its call where a value of `want` is
    /// expected, and the call with no arguments (defaults filling the rest)
    /// gives one: `if ready`, `take(get_n)` for an i32 parameter. The name,
    /// parens stripped, or null. Callers ask only once `e` itself failed to
    /// convert: where the function value fits (`take_fn(get_n)`), taking it
    /// is legal and nothing is asked.
    fn uncalled_fn_name(self, e: *Expr?, want: *Type?) -> *Expr? {
        if e == &null || want == &null || e->is_poisoned() || e->type_ == &null {
            return &null
        }

        var *fp? = dyn_cast_if_present<FunctionPointerType>(
            canon_unqual(e->type_),
        )

        if fp == &null || fp->return_type == &null {
            return &null
        }

        if self.implicit(unwrap!(fp->return_type), want) == ImplicitRank::None {
            return &null
        }

        var *x? = self.tu.strip_parens(e)
        if x == &null {
            return &null
        }

        // A pointer value has no defaults to fill its parameters; only a
        // function declaration does.
        if fp->params.size() > 0 {
            var *f? = dyn_cast_if_present<FunctionDecl>(self.tu.name_decl(x))
            if f == &null || !decl_takes_no_args(unwrap!(f)) {
                return &null
            }
        }

        return x
    }

    /// `t` as the declaration being typed reads it: every type its
    /// `requires __builtin_is_same<A, B>()` clauses equate is one type
    /// (SemaContext::same_types). `t` itself outside such a declaration.
    fn unified(self, t: *Type?) -> *Type? {
        return unified_through(self.sc, t, &null)
    }

    /// Whether `t` is a type parameter, or an associated type or lane query
    /// of one (`T`, `T::Item`, `__builtin_simd_lane<T>`): a type the body
    /// knows only by its bounds.
    fn is_rigid(self, t: *Type?) -> bool {
        var *c? = canon_unqual(t)
        if c != &null && isa<LaneQueryType>(c) {
            return true
        }

        while c != &null && isa<AssocType>(c) {
            c = canon_unqual(cast<AssocType>(c)->base)
        }

        return c != &null && isa<GenericParamType>(c) && !cast<GenericParamType>(c)->is_pack
    }

    /// Whether nothing the body being typed knows converts a `from` to a
    /// `to`, one of them dependent: a `T` it knows only by its bounds, or a
    /// number, is no Kairo record; two records are not one type when they
    /// are different ones, or one at arguments _apart tells apart. A
    /// `: type` parameter, a C++ record and a class that derives anything
    /// stay each instance's question.
    fn never_converts(self, from_in: *Type?, to_in: *Type?) -> bool {
        var *to?   = canon_unqual(self.unified(self.tu.as_value(to_in)))
        var *from? = canon_unqual(self.unified(self.tu.as_value(from_in)))
        if self.tu.nullable_inner(to) != &null {
            to   = canon_unqual(self.tu.strip_nullable(to))
            from = canon_unqual(self.tu.strip_nullable(from))
        }

        if from == &null
            || to == &null
            || !(from->is_dependent() || to->is_dependent())
            || self._is_interface(to) {
            return false
        }

        if self.implicit(from, to) != ImplicitRank::None {
            return false
        }

        var *gp? = self.tu.checked_param(from)
        var bare = gp != &null
            && !gp->is_pack
            && !gp->is_const_param
            && !decl_is_imported(gp->owner)
        if bare && !to->is_dependent() && self.tu.kind_of(to) != BuiltinKind::COUNT {
            return true
        }

        var *fp? = self.tu.pointee(from)
        var *tp? = self.tu.pointee(to)
        if fp != &null && tp != &null {
            return self._apart(fp, tp)
        }

        if !isa<RecordType>(to) || decl_is_imported(cast<RecordType>(to)->decl) {
            return false
        }

        if bare || self.tu.kind_of(from) != BuiltinKind::COUNT {
            return true
        }

        if !isa<RecordType>(from) || decl_is_imported(cast<RecordType>(from)->decl) {
            return false
        }

        if cast<RecordType>(from)->decl == cast<RecordType>(to)->decl {
            return self._apart(from, to)
        }

        // A slice's and a vector's views are conversions of their own.
        if self.tu.is_slice(to) {
            return false
        }

        var *cd? = dyn_cast_if_present<ClassDecl>(
            NameLookup::representative(cast<RecordType>(from)->decl),
        )

        return cd == &null || cd->derives_list.size() == 0
    }

    /// `t` is the Self of an interface, as a requirement called through a
    /// bound names it (`a.cmp(b)`): the parameter bounded by it.
    priv fn _is_interface(self, t: *Type) -> bool {
        return isa<RecordType>(t) && isa_and_present<InterfaceDecl>(cast<RecordType>(t)->decl)
    }

    /// Type arguments (or pointees) `a` and `b` are two types to the body
    /// being typed: one is a parameter checked against its bounds and the
    /// other a concrete type or another parameter, or both are one record
    /// or pointer over two such types. Unsure is false.
    priv fn _apart(self, a_in: *Type?, b_in: *Type?) -> bool {
        var *a? = canon_unqual(self.unified(a_in))
        var *b? = canon_unqual(self.unified(b_in))
        if a == &null
            || b == &null
            || self.tu.same_unqual(a, b)
            || self._is_interface(a)
            || self._is_interface(b) {
            return false
        }

        // One with a `derives` bound may be, or point to, what the other is.
        var *ga? = self.tu.checked_param(a)
        var *gb? = self.tu.checked_param(b)
        if ga != &null && (ga->is_pack || ga->is_const_param || decl_is_imported(ga->owner))
            || gb != &null && (gb->is_pack || gb->is_const_param || decl_is_imported(gb->owner)) {
            return false
        }

        if ga != &null && gb != &null {
            return true
        }

        if ga != &null {
            return !b->is_dependent() && !b->is_instantiation_dependent()
        }

        if gb != &null {
            return !a->is_dependent() && !a->is_instantiation_dependent()
        }

        var *ia? = self.tu.nullable_inner(a)
        var *ib? = self.tu.nullable_inner(b)
        if ia != &null && ib != &null {
            return self._apart(ia, ib)
        }

        var *pa? = self.tu.pointee(a)
        var *pb? = self.tu.pointee(b)
        if pa != &null && pb != &null {
            return self._apart(pa, pb)
        }

        if !isa<RecordType>(a) || !isa<RecordType>(b) {
            return false
        }

        var *ra = cast<RecordType>(a)
        var *rb = cast<RecordType>(b)
        if ra->decl != rb->decl || ra->args.size() != rb->args.size() {
            return false
        }

        for var i: usize = 0; i < ra->args.size(); ++i {
            if self._apart(ra->args[i], rb->args[i]) {
                return true
            }
        }

        return self._apart(ra->outer, rb->outer)
    }

    /// The equalities `f`'s body may rely on, appended to `out` as
    /// SemaContext::same_types holds them: from `f`'s own `requires`,
    /// its record's, its extension's, and the extended record's read at
    /// the extension's target.
    fn same_type_facts(self, f: *FunctionDecl?, out: unsafe *[*Type]) {
        if f == &null {
            return
        }

        self._same_from(f->requires_clause, &null, out)
        var *ext? = decl_extension_of(f)
        if ext != &null {
            self._same_from(decl_requires_clause(ext), &null, out)
            if ext->target != &null && unwrap!(ext->target)->canonical != &null {
                var *tc? = canon_unqual(unwrap!(ext->target)->canonical)
                var *rd? = self.tu.record_decl(tc)
                if rd != &null {
                    var s = Substitution(self.sc)
                    s.keep_unbound = true
                    s.bind_from_record(tc)
                    self._same_from(
                        decl_requires_clause(
                            NameLookup::representative(self.tu.pattern_of(rd)),
                        ),
                        &s,
                        out,
                    )
                }
            }

            return
        }

        if f->semantic_dc != &null {
            self._same_from(
                decl_requires_clause(unwrap!(f->semantic_dc)->owner_decl()),
                &null,
                out,
            )
        }
    }

    /// The `__builtin_is_same<A, B>()` conjuncts of `req`, each read
    /// through `s` when it is given. The side that is replaced is a type
    /// the body knows only by its bounds; an equality of two types that
    /// are neither is no fact a body can use and is left out.
    priv fn _same_from(self, req: *Expr?, s: *Substitution?, out: unsafe *[*Type]) {
        var *e? = self.tu.strip_parens(req)
        if e == &null {
            return
        }

        var *b? = dyn_cast<Expressions::BinaryOperatorExpr>(e)
        if b != &null {
            if b->op_token.kind == TokenKind::OpAmpAmp || b->op_token.kind == TokenKind::KwAnd {
                self._same_from(b->lhs, s, out)
                self._same_from(b->rhs, s, out)
            }

            return
        }

        var *c? = dyn_cast<Expressions::CallExpr>(e)
        if c == &null || c->args.size() != 0 {
            return
        }

        var *callee? = callee_decl(c)
        if callee == &null || self.tu.decl_name(callee) != "__builtin_is_same" {
            return
        }

        var *ni? = dyn_cast_if_present<NamedIdentExpr>(
            self.tu.strip_parens(c->callee),
        )

        if ni == &null || ni->generic_args.size() != 2 {
            return
        }

        // Each side as the equalities found so far read it, so a chain
        // (`A` is `B`, `B` is `i32`) ends at one type.
        var *l? = self._same_side(ni->generic_args.get(0)->ty, s)
        var *r? = self._same_side(ni->generic_args.get(1)->ty, s)
        if !out->is_empty() {
            l = canon_unqual(unified_through(self.sc, l, out))
            r = canon_unqual(unified_through(self.sc, r, out))
        }

        if l == &null || r == &null || l == r {
            return
        }

        // A concrete side is the one kept.
        var *kept? = l
        var *gone? = r
        if !self.is_rigid(r) || (self.is_rigid(l) && !r->is_dependent()) {
            kept = r
            gone = l
        }

        if !self.is_rigid(gone) {
            return
        }

        for var i: usize = 0; i + 1 < out->size(); i += 2 {
            if (*out)[i] == gone {
                (*out)[i] = kept
            }
        }

        out->push(kept)
        out->push(gone)
    }

    priv fn _same_side(self, t: *Type?, s: *Substitution?) -> *Type? {
        if t == &null || t->canonical == &null {
            return &null
        }

        var *c? = canon_unqual(t->canonical)
        if s != &null && c != &null {
            c = canon_unqual(s->substitute(c))
        }

        return c
    }

    /// implicit() without the user rung (`@implicit op as`, array -> slice):
    /// the language's own lattice only. What a JOIN asks: an if/match arm
    /// or a binary operand must not be converted by a user function nobody
    /// wrote a target for.
    fn implicit_builtin(self, from: *Type?, to: *Type?) -> ImplicitRank {
        return self._seq(self.unified(from), self.unified(to), false)
    }

    /// `user`: the view and `@implicit` rungs are open. At most ONE of
    /// them applies per sequence: the nullable rung below recurses with it
    /// closed, so `T -> U?` never hides a user conversion under the wrap.
    priv fn _seq(self, from: *Type?, to: *Type?, user: bool) -> ImplicitRank {
        if from == &null || to == &null {
            return ImplicitRank::None
        }

        if from == to {
            return ImplicitRank::Exact
        }

        if self.tu.is_never(from) {
            return ImplicitRank::Converted
        }

        // C++ references. Only imported signatures carry them (Kairo has no
        // spelling), so this is the rule every `const T&` parameter in a
        // header is judged by.
        if isa<CXXLValueRefType>(to) || isa<CXXRValueRefType>(to) {
            return self._bind_ref(from, to)
        }

        // A reference READ as a value is its referee (lvalue-to-rvalue): a
        // `const T&` return converts wherever a T would.
        if isa<CXXLValueRefType>(from) {
            return self._seq(cast<CXXLValueRefType>(from)->referee, to, user)
        }

        if isa<CXXRValueRefType>(from) {
            return self._seq(cast<CXXRValueRefType>(from)->referee, to, user)
        }

        // Top-level cv is not part of a VALUE: the read strips it and
        // copy-initialization ignores it on the target. `const i32 -> i32`
        // and `i32 -> const i32` are both the identity.
        var *fu? = canon_unqual(from)
        var *tq? = canon_unqual(to)
        if self.tu.same_unqual(fu, tq) {
            return ImplicitRank::Exact
        }

        // primitives
        var fk = self.tu.kind_of(fu)
        var tk = self.tu.kind_of(tq)
        if fk != BuiltinKind::COUNT && tk != BuiltinKind::COUNT {
            if self.classify(fk, tk) == ConvClass::W {
                return if (self.implicit_enabled()) => (ImplicitRank::Converted)
                       else => ImplicitRank::None
            }

            return ImplicitRank::None
        }

        // T -> T?  (and *D -> *B?, i32 -> i64?, both via the inner)
        var *to_inner? = self.tu.nullable_inner(tq)
        if to_inner != &null {
            var *from_inner? = self.tu.nullable_inner(fu)
            // One level per conversion (Compiler/Spec/Nullables.md#nested-nullables): a value becomes
            // present in ONE `?`. `T -> (T?)?` would be two wraps, which no
            // single constructor of Null<Null<T>> is: C++ refuses
            // the second user conversion, and so does Kairo. `T? -> (T?)?`
            // wraps the whole nullable, its null included, as the present
            // outer value.
            if from_inner == &null && self.tu.nullable_inner(to_inner) != &null {
                return ImplicitRank::None
            }

            if from_inner != &null && self.tu.same_unqual(canon_unqual(to_inner), fu) {
                return ImplicitRank::Converted
            }

            if from_inner != &null {
                // T? -> U?: only when the inners relate; never Exact (different type).
                return if (self._seq(
                           from_inner,
                           to_inner,
                           false,
                       ) != ImplicitRank::None) => (ImplicitRank::Converted)
                       else => ImplicitRank::None
            }

            return if (self._seq(
                       fu,
                       to_inner,
                       false,
                   ) != ImplicitRank::None) => (ImplicitRank::Converted)
                   else => ImplicitRank::None
        }

        // Pointers: qualification ([conv.qual]) and derived-to-base, same
        // safety on both sides.
        var *fp? = self.tu.pointee(fu)
        var *tp? = self.tu.pointee(tq)
        if fp != &null && tp != &null {
            if self.tu.is_unsafe_ptr(fu) != self.tu.is_unsafe_ptr(tq) {
                return ImplicitRank::None
            }

            // A qualifier the pointee loses is never implicit.
            if !self._quals_kept(fp, tp) {
                return ImplicitRank::None
            }

            var *fd? = self.tu.record_decl(fp)
            var *td? = self.tu.record_decl(tp)
            if fd != &null
                && td != &null
                && fd != td
                && Substitution(self.sc).derives_from(fp, tp) {
                return ImplicitRank::Converted
            }

            // `*T` to a base that T's `derives` bound proves.
            if td != &null && Substitution(self.sc).bound_derives_from(fp, tp) {
                return ImplicitRank::Converted
            }

            if self._qual_conv(fu, tq, true) {
                return ImplicitRank::Converted
            }

            // `unsafe *T -> unsafe *void`, C's own implicit erasure: unsafe
            // pointers ARE C pointers, and without it every call into a
            // `void *` parameter needs a cast the spec never spells. Raw only
            // (a safe `*void` stays behind `as`, it drops the pointee type
            // AMT tracks), and cv-preserving: _quals_kept above already
            // refused `unsafe *const T -> unsafe *void`.
            if self.tu.is_unsafe_ptr(fu)
                && self.tu.is_void(canon_unqual(tp))
                && !self.tu.is_void(canon_unqual(fp)) {
                return ImplicitRank::Converted
            }

            return ImplicitRank::None
        }

        // `fn` values: the same signature, and an effect the target allows
        // (Compiler/Spec/Panic.md#declared-sets). A function whose set is S converts to a `fn` type
        // whose set is S' only when S is a subset of S'; one that does not
        // panic converts to any panicking `fn` type. The effect is in the
        // canonical, so only the effect can differ here.
        //
        // A raw `unsafe fn` widens to the `fn` value of its signature (a
        // function pointer is one of the things a `fn` value holds); a `fn`
        // value never narrows to raw, since it may hold a capturing closure
        // that has no function pointer to give (ExprTyper::check_convertible
        // says so, SC001E).
        if isa_and_present<FunctionPointerType>(fu) && isa_and_present<FunctionPointerType>(tq) {
            var *ff = cast<FunctionPointerType>(unwrap!(fu))
            var *tf = cast<FunctionPointerType>(unwrap!(tq))
            if tf->is_raw && !ff->is_raw {
                return ImplicitRank::None
            }

            // A calling convention converts only to itself, either way.
            if tf->call_conv != ff->call_conv {
                return ImplicitRank::None
            }

            // As a C++17 `noexcept` pointer: a raw one that may unwind is
            // no `@unwind(never)` one, the other way is implicit.
            if tf->is_noexcept && ff->is_raw && !ff->is_noexcept {
                return ImplicitRank::None
            }

            return if (self._fn_effect_widens(ff, tf)
                       && !self.raw_effect_differs(ff, tf)) => (ImplicitRank::Converted)
                   else => ImplicitRank::None
        }

        if !user {
            return ImplicitRank::None
        }

        // `[T;]` / `[T]` -> `[const T;]`: a read-only view of the same
        // elements, the slice counterpart of `*T -> *const T`, ranked as it
        // is. Not under a `?` (like the array view): EmitIR builds the Slice
        // only where the target is the slice itself.
        if self.views_as_const_slice(fu, tq) {
            return ImplicitRank::Converted
        }

        // `[T; N]` -> `[T;]`: a view of the array, nothing copied. The one
        // container conversion the compiler owns, because an array has no
        // body to declare an `op as` in. EmitIR builds the Slice.
        if self.array_views_as(from, tq) {
            return ImplicitRank::Converted
        }

        // `@implicit fn op as (self) -> T` on the source.
        if self.implicit_op(from, tq) != &null {
            return ImplicitRank::Converted
        }

        return ImplicitRank::None
    }

    /// Both are raw `unsafe fn` types of one signature and one's panic effect
    /// is within the other's, but they are not equal. A raw pointer holds no
    /// wrapper, and a panicking function returns a different C++ type than a
    /// plain one, so a raw conversion keeps the effect exactly.
    fn raw_effect_differs(self, a: *FunctionPointerType, b: *FunctionPointerType) -> bool {
        return a->is_raw
            && b->is_raw
            && self._fn_effect_widens(a, b) != self._fn_effect_widens(b, a)
    }

    /// `a` and `b` are one signature (parameters, modes, result) and `a`'s
    /// panic effect is within `b`'s: `a` does not panic, or both do and
    /// `a`'s set is a subset of `b`'s. `named`: a function named where a
    /// `b` is wanted, whose own `unsafe fn` parameter also takes what an
    /// `@unwind(never)` one of `b` gives it.
    priv fn _fn_effect_widens(self,
                              a:     *FunctionPointerType,
                              b:     *FunctionPointerType,
                              named: bool = false) -> bool {
        if a->return_type != b->return_type || a->params.size() != b->params.size() {
            return false
        }

        if a->is_unprototyped != b->is_unprototyped {
            return false
        }

        for var i: usize = 0; i < a->params.size(); ++i {
            if a->params[i] != b->params[i]
                && !(named && self._never_twin(a->params[i], b->params[i])) {
                return false
            }

            var ma = if (i < a->modes.size()) => (a->modes[i]) else => ParamMode::Value
            var mb = if (i < b->modes.size()) => (b->modes[i]) else => ParamMode::Value
            if ma != mb {
                return false
            }
        }

        if !a->canon_panics {
            return true
        }

        if !b->canon_panics {
            return false
        }

        for var i: usize = 0; i < a->panic_set.size(); ++i {
            var found = false
            for var j: usize = 0; j < b->panic_set.size(); ++j {
                if a->panic_set[i] == b->panic_set[j] {
                    found = true
                    break
                }
            }

            if !found {
                return false
            }
        }

        return true
    }

    /// # functions that do not unwind

    /// `never` is the `@unwind(never)` form of the raw function type `t`.
    priv fn _never_twin(self, t: *Type, never: *Type) -> bool {
        var *f? = dyn_cast<FunctionPointerType>(t)
        return f != &null
            && f->is_raw
            && !f->is_noexcept
            && self.sc->types->fn_with_raw(f, true, true) == never
    }

    /// The links of `n`'s redeclaration chain, `ring`, that say nothing
    /// unwinds (`never`) and that something may (`may`).
    fn unwind_links(self,
                    n:            *FunctionDecl,
                    @inout ring:  [*Decl],
                    @inout never: *FunctionDecl?,
                    @inout may:   *FunctionDecl?) {
        var *tbl = self.sc->imm_table()
        NameLookup::collect_chain(unsafe (n as *Decl), &ring)
        for var i: usize = 0; i < ring.size(); ++i {
            var *cur = cast<FunctionDecl>(ring[i])
            if never == &null && AttrFacts::find_unwind(cur, true, tbl) != &null {
                never = cur
            }

            if may == &null && AttrFacts::find_unwind(cur, false, tbl) != &null {
                may = cur
            }
        }
    }

    /// Whether `n` is spelled `noexcept`. StmtTyping writes this answer into
    /// FunctionDecl::no_unwind, but only once it types `n`, and a name is a
    /// value before that. A function with ffi linkage, or one a header
    /// declares, is `noexcept` when the header says so, over any attribute
    /// and -funwind; on a definition no header declares, `@unwind(never)` is
    /// the whole specification. Any other function is `noexcept` with
    /// `@unwind(never)` on a link, and without it when no link says
    /// `@unwind` and the compile is not -funwind.
    fn spelled_noexcept(self, n: *FunctionDecl) -> bool {
        if n->has_ffi_linkage() || n->clang_decl != &null {
            return n->ffi_noexcept
                || n->clang_decl == &null
                    && !n->ffi_header_twin
                    && n->has_body()
                    && AttrFacts::find_unwind(n, true, self.sc->imm_table()) != &null
        }

        var unsafe *head = n->first_decl()
        if decl_is_imported(unsafe (head as *FunctionDecl?)) {
            return head->ffi_noexcept
        }

        var ring:  [*Decl]
        var never: *FunctionDecl? = null
        var may:   *FunctionDecl? = null
        self.unwind_links(n, &ring, &never, &may)
        return never != &null || may == &null && !self.sc->unwind_all_on()
    }

    /// No exception leaves a call of `f`: it is spelled `noexcept`, or it is a
    /// C function of a header or the definition of one.
    fn never_unwinds(self, f: *FunctionDecl) -> bool {
        var unsafe *head = f->first_decl()
        return self.spelled_noexcept(f)
            || decl_is_imported(unsafe (head as *FunctionDecl?))
                && ForeignInstantiate::decl_c_unspecified(
                    unsafe (head as *FunctionDecl?),
                )
    }

    /// How `f` goes to an `@unwind(never)` pointer by its name: `Exact` when
    /// no exception leaves it, `Converted` when it is written in Kairo without
    /// `@unwind` but its C++ name is not `noexcept` (an `ffi` function,
    /// -funwind), `None` otherwise.
    priv fn _never_rank(self, f: *FunctionDecl) -> ImplicitRank {
        if self.never_unwinds(f) {
            return ImplicitRank::Exact
        }

        var unsafe *head = f->first_decl()
        if decl_is_imported(unsafe (head as *FunctionDecl?)) {
            return ImplicitRank::None
        }

        var ring:  [*Decl]
        var never: *FunctionDecl? = null
        var may:   *FunctionDecl? = null
        self.unwind_links(f, &ring, &never, &may)
        return if (may == &null) => (ImplicitRank::Converted) else => ImplicitRank::None
    }

    /// How the function `f` of type `ff`, or a closure that captures nothing
    /// (`f` null), goes by its name to the raw pointer `tf`: one signature and
    /// panic effect, except that `tf` and its function-pointer parameters may
    /// be `@unwind(never)` where `ff`'s are not.
    fn name_rank(self,
                 f:  *FunctionDecl?,
                 ff: *FunctionPointerType,
                 tf: *FunctionPointerType) -> ImplicitRank {
        if !ff->is_raw
            || !tf->is_raw
            || ff->call_conv != tf->call_conv
            || !self._fn_effect_widens(ff, tf, true)
            || ff->canon_panics != tf->canon_panics
            || ff->panic_set.size() != tf->panic_set.size() {
            return ImplicitRank::None
        }

        var r = ImplicitRank::Exact
        if tf->is_noexcept && !ff->is_noexcept {
            r =      if (f != &null) => (self._never_rank(unwrap!(f)))
                else if (self.sc->unwind_all_on()) => (ImplicitRank::Converted)
                else => ImplicitRank::Exact
        }

        if r == ImplicitRank::Exact && !self._fn_effect_widens(ff, tf) {
            return ImplicitRank::Converted
        }

        return r
    }

    /// C++ types `e`, a value of the raw function type `t`, as a pointer to a
    /// `noexcept` function: its Kairo type says `@unwind(never)`, it names a
    /// function that is spelled `noexcept` or is a closure of one, or a header
    /// declares what it reads or calls so
    fn cxx_noexcept_value(self, e: *Expr?, t: *FunctionPointerType) -> bool {
        if t->is_noexcept {
            return true
        }

        var *x? = strip_unsafe(e)
        if x == &null {
            return false
        }

        if isa<Expressions::ClosureExpr>(x) {
            return !self.sc->unwind_all_on()
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(self.tu.name_decl(x))
        return if (f != &null) => (self.spelled_noexcept(unwrap!(f)))
               else => reads_noexcept_fn(x)
    }

    /// How `e`, of type `from`, goes to `to` where the types alone do not
    /// convert: `to` is an `@unwind(never)` pointer, or one that takes such a
    /// pointer, and `e` names a function or is a closure that captures nothing
    /// (name_rank), itself or in every arm of a value `if`, `match`, `try` or
    /// `??`. A function's own type does not say that it cannot unwind: it would
    /// name a different C++ type in every instance deduced from the name.
    /// ExprTyper::take_noexcept gives the names their type at `to`.
    fn noexcept_value(self, e: *Expr?, from: *Type?, to: *Type?) -> ImplicitRank {
        var *lr? = dyn_cast_if_present<CXXLValueRefType>(to)
        if lr != &null && !canon_has_const(lr->referee) {
            return ImplicitRank::None
        }

        var *want? = self.tu.as_value(to)
        var *tf?   = never_raw_fn(self.tu.strip_nullable(want))
        return if (tf != &null) => (self._named_value(e, from, unwrap!(want), unwrap!(tf)))
               else => ImplicitRank::None
    }

    /// noexcept_value of `e` at `want`, which is `tf` or `tf?`.
    priv fn _named_value(self,
                         e:    *Expr?,
                         from: *Type?,
                         want: *Type,
                         tf:   *FunctionPointerType) -> ImplicitRank {
        // `unsafe f` names `f`
        var *x? = self.tu.strip_parens(e)
        while isa_and_present<Expressions::UnsafeExpr>(x) {
            x = self.tu.strip_parens(
                cast<Expressions::UnsafeExpr>(unwrap!(x))->operand,
            )
        }

        if x == &null {
            return ImplicitRank::None
        }

        var *nl? = dyn_cast<NullLiteralExpr>(x)
        if nl != &null {
            return if (nl->is_ref || self.tu.nullable_inner(want) != &null) => (ImplicitRank::Exact)
                   else => ImplicitRank::None
        }

        var arms: [*Expr?]
        var *bin?          = dyn_cast<Expressions::BinaryOperatorExpr>(x)
        if bin != &null && bin->op_token.kind == TokenKind::OpQuestionQuestion {
            var *left? = self.tu.nullable_inner(
                self.tu.as_value(bin->lhs->type_),
            )

            if left == &null || self.implicit(left, want) == ImplicitRank::None {
                return ImplicitRank::None
            }

            arms.push(bin->rhs)
        } else if !value_arms_of(unwrap!(x), &arms) {
            var *ff? = dyn_cast_if_present<FunctionPointerType>(
                canon_unqual(from),
            )

            var *f? = dyn_cast_if_present<FunctionDecl>(self.tu.name_decl(x))
            if ff == &null || (f == &null && !isa<Expressions::ClosureExpr>(x)) {
                return ImplicitRank::None
            }

            return self.name_rank(f, unwrap!(ff), tf)
        }

        var r = ImplicitRank::Exact
        for var i: usize = 0; i < arms.size(); ++i {
            var *a? = arms[i]
            if a == &null || self.implicit(a->type_, want) != ImplicitRank::None {
                continue
            }

            var ar = self._named_value(a, a->type_, want, tf)
            if ar == ImplicitRank::None {
                return ar
            }

            if ar == ImplicitRank::Converted {
                r = ar
            }
        }

        return r
    }

    /// A slice or a vector of T seen as the slice `to` of `const T`: the
    /// qualifier is only added, never lost (`[const T;] -> [T;]` is no
    /// conversion), and the element is otherwise the same type.
    fn views_as_const_slice(self, from: *Type?, to: *Type?) -> bool {
        var *fu? = canon_unqual(from)
        if fu == &null
            || !self.tu.is_slice(to)
            || !(self.tu.is_slice(fu) || self.tu.is_vector_like(fu)) {
            return false
        }

        // The two-word Vector declares its views itself (`@implicit op
        // as`): the conversion is that operator's, selected like any other.
        if self.tu.is_vector_like(fu) && self.tu.sc->well_known->two_word() {
            return false
        }

        var want = self.tu.record_args(to)
        var have = self.tu.record_args(fu)
        if want.size() != 1 || have.size() != 1 {
            return false
        }

        return canon_has_const(want[0])
            && !canon_has_const(have[0])
            && quals_fit(have[0], want[0])
            && canon_unqual(want[0]) == canon_unqual(have[0])
    }

    /// `[T; N]` seen as the slice `to`: `[T;]`, or `[const T;]`. A const
    /// array views only as `[const T;]`: the view must not launder the
    /// qualifier away. Type-level only: a `const` BINDING's constness is not
    /// in its type, and clang rejects the `const T*` -> `T*` that leaks.
    fn array_views_as(self, from: *Type, to: *Type?) -> bool {
        var *elem? = self.tu.element_of(from)
        if elem == &null || !self.tu.is_slice(to) {
            return false
        }

        // rows of a run-time length are no run of one-size objects
        if runtime_array_of(elem) != &null {
            return false
        }

        var args = self.tu.record_args(to)
        if args.size() != 1 {
            return false
        }

        var *want = args[0]
        if canon_unqual(want) != canon_unqual(elem) || !quals_fit(elem, want) {
            return false
        }

        return canon_has_const(want) || !canon_has_const(from)
    }

    /// `&a` / `&v` for an `@inout x: [T;]` parameter: a mutable array or
    /// vector lvalue binds a view of its own storage, the one a by-value
    /// argument converts to. The view is a temporary, so element writes
    /// reach the source and a reassignment of `x` stays in the call; a
    /// vector's length can't change through it. Concrete slices only: a
    /// generic `[T;]` deduces from the argument itself.
    fn inout_slice_view(self,
                        from:       *Type?,
                        to:         *Type?,
                        cat:        Expr::ValueCategory,
                        from_const: bool) -> bool {
        var *fu? = canon_unqual(from)
        var *tq? = canon_unqual(to)
        if fu == &null
            || tq == &null
            || cat != Expr::ValueCategory::LValue
            || from_const
            || canon_has_const(from) {
            return false
        }

        if tq->is_dependent() || !self.tu.is_slice(tq) {
            return false
        }

        var args = self.tu.record_args(tq)
        if args.size() != 1 || canon_has_const(args[0]) {
            return false
        }

        if self.tu.element_of(fu) == &null && !self.tu.is_vector_like(fu) {
            return false
        }

        return self.implicit(fu, tq) != ImplicitRank::None
    }

    /// The `@implicit op as` on `from` whose result is exactly `to`, or
    /// null. EXACT: no second conversion rides on the result, so `A -> B`
    /// and `B -> C` never chain into `A -> C`. A const source needs a
    /// `const self` operator. Two matches (an own and an inherited one) is
    /// the first: own members come first in the walk and hide the base's.
    /// A member and an extension, or two extensions, that both declare the
    /// conversion are still one answer here (a rank is asked many times per
    /// call); implicit_ops lists them for the site that accepts one.
    fn implicit_op(self, from: *Type, to: *Type?) -> *FunctionDecl? {
        if to == &null {
            return &null
        }

        var all: [*FunctionDecl]
        self.implicit_ops(from, to, &all, true)
        return if (all.size() > 0) => (all[0]) else => &null
    }

    /// Every `@implicit op as` that takes `from` to exactly `to`, in
    /// lookup order: the type's own members, then the extensions this TU
    /// sees, then the bases'. `first` stops at one. A null `to` lists
    /// every one `from` has, whatever it yields.
    fn implicit_ops(self, from: *Type, to: *Type?, out: *[*FunctionDecl], first: bool = false) {
        var *fu? = canon_unqual(from)
        var *tq? = canon_unqual(to)
        if fu == &null || (to != &null && tq == &null) {
            return
        }

        var cands: [*Decl]
        self._ml.lookup(
            fu,
            DeclName::op_name(TokenKind::KwAs, TokenKind::TkUnknown),
            &cands,
        )

        for var i: usize = 0; i < cands.size(); ++i {
            var *f? = dyn_cast<FunctionDecl>(cands[i])
            if f == &null || f->is_poisoned() || !OperatorFacts::is_implicit_conv(f) {
                continue
            }

            // `requires` false for this source: it has no such operator
            if ((self_quals(from) & QUAL_CONST) != 0 && !f->is_const())
                || ConformanceChecking(self.sc).value_dropped(f, fu) {
                continue
            }

            if to == &null || self.conversion_yields(f, fu, tq) {
                out->push(f)
                if first {
                    return
                }
            }
        }
    }

    /// The `op as` `f`, applied to a source of canonical type `fu`, yields
    /// exactly `tq` (both cv-free). A member's result is read through the
    /// instance's bindings (`Vector<T>`'s `-> [T;]` on a `Vector<i32>`); an
    /// extension's through the bindings `fu` gives the extension's own
    /// parameters (`extend <T> [T] { fn op as (const self) -> Box<T> }` on a
    /// `[i32]` yields `Box<i32>`). An extension is asked whether it applies
    /// to `fu` at all first: its members are indexed by the target's
    /// primary, so `extend Wrap<i32>` is a candidate on every `Wrap<X>`.
    fn conversion_yields(self, f: *FunctionDecl?, fu: *Type?, tq: *Type?) -> bool {
        if f == &null || f->return_type == &null || unwrap!(f->return_type)->canonical == &null {
            return false
        }

        var *rt?  = canon_unqual(unwrap!(f->return_type)->canonical)
        var *ext? = decl_extension_of(f)
        if ext == &null {
            if !isa<RecordType>(unwrap!(fu)) {
                return rt == tq
            }

            var *pat? = NameLookup::representative(
                self.tu.pattern_of(self.tu.record_decl(fu)),
            )

            var args = self.tu.record_args(fu)
            return self._same_through(rt, tq, pat, &args)
        }

        var binds: [*Type?]
        if !self.extension_binds(f, fu, &binds) {
            return false
        }

        if !unwrap!(rt)->is_dependent() {
            return rt == tq
        }

        return self._bind_through(rt, tq, ext, &binds)
    }

    /// What a source of canonical type `fu` gives the generic parameters
    /// of the extension `f` is declared in, one per parameter, into
    /// `binds`. False when the extension does not apply to `fu`, or when
    /// its target leaves a parameter unfixed.
    fn extension_binds(self, f: *FunctionDecl, fu: *Type?, binds: *[*Type?]) -> bool {
        var *ext? = decl_extension_of(f)
        if ext == &null || ext->target == &null || unwrap!(ext->target)->canonical == &null {
            return false
        }

        // A dependent source (`Wrap<T>` in a generic body) fixes nothing:
        // which extension applies is the instance's to say.
        if unwrap!(fu)->is_dependent() {
            return false
        }

        binds->clear()
        binds->resize(ext->generic_params.size(), &null)
        if !self._bind_through(
            canon_unqual(unwrap!(ext->target)->canonical),
            fu,
            ext,
            binds,
        ) {
            return false
        }

        for var i: usize = 0; i < binds->size(); ++i {
            if (*binds)[i] == &null {
                return false
            }
        }

        return true
    }

    /// Match `pattern`, a type written with the generic parameters of
    /// `owner`, against the concrete `concrete`, filling `binds` (one
    /// slot per parameter of `owner`, null until met): a parameter binds on
    /// its first sight and must read the same type at every later one.
    priv fn _bind_through(self,
                          pattern:  *Type?,
                          concrete: *Type?,
                          owner:    *Decl,
                          binds:    *[*Type?]) -> bool {
        if pattern == &null || concrete == &null {
            return false
        }

        if pattern == concrete {
            return true
        }

        if !pattern->is_dependent() {
            return false
        }

        if isa<GenericParamType>(pattern) {
            var *g = cast<GenericParamType>(pattern)
            if g->owner != owner || (g->param_index as usize) >= binds->size() {
                return false
            }

            if (*binds)[g->param_index as usize] == &null {
                (*binds)[g->param_index as usize] = concrete
                return true
            }

            return (*binds)[g->param_index as usize] == concrete
        }

        if isa<QualifiedType>(pattern) {
            if canon_quals(pattern) != canon_quals(concrete) {
                return false
            }

            return self._bind_through(
                canon_unqual(pattern),
                canon_unqual(concrete),
                owner,
                binds,
            )
        }

        if isa<PointerType>(pattern) {
            if !isa<PointerType>(concrete)
                || self.tu.is_unsafe_ptr(pattern) != self.tu.is_unsafe_ptr(
                    concrete,
                ) {
                return false
            }

            return self._bind_through(
                cast<PointerType>(pattern)->pointee,
                cast<PointerType>(concrete)->pointee,
                owner,
                binds,
            )
        }

        if isa<NullableType>(pattern) {
            if !isa<NullableType>(concrete) {
                return false
            }

            return self._bind_through(
                cast<NullableType>(pattern)->inner,
                cast<NullableType>(concrete)->inner,
                owner,
                binds,
            )
        }

        if isa<RecordType>(pattern) {
            if !isa<RecordType>(concrete) {
                return false
            }

            var *pd? = NameLookup::representative(
                self.tu.pattern_of(self.tu.record_decl(pattern)),
            )

            var *cd? = NameLookup::representative(
                self.tu.pattern_of(self.tu.record_decl(concrete)),
            )

            if pd != cd {
                return false
            }

            var pa = self.tu.record_args(pattern)
            var ca = self.tu.record_args(concrete)
            if pa.size() != ca.size() {
                return false
            }

            for var i: usize = 0; i < pa.size(); ++i {
                // An argument nobody wrote: `cxx::std::vector<T>` is
                // `vector<T, _Allocator>` until T is known, the second
                // argument being the C++ template's own defaulted parameter.
                // It matches whatever the concrete instance has there:
                // Sema cannot form the instance the default gives, and C++
                // checks the call it is handed against the target.
                var *pg? = dyn_cast_if_present<GenericParamType>(
                    canon_unqual(pa[i]),
                )

                if pg != &null && pg->owner != owner && decl_is_imported(pd) {
                    continue
                }

                if !self._bind_through(pa[i], ca[i], owner, binds) {
                    return false
                }
            }

            return true
        }

        return false
    }

    /// A non-explicit C++ conversion function of the imported record `from`
    /// whose result, cv and reference dropped, is the record `to`, or null.
    /// What C++ applies implicitly at a call ([class.conv.fct]); Kairo applies
    /// it only at a C++ callee under -fcxx-implicit-conv, and
    /// `as` reaches it through the `op as` rung regardless.
    /// `any_explicit` admits an `explicit` one too: what `as` reaches, for a
    /// diagnostic that suggests the cast.
    fn cxx_conversion_op(self,
                         from:         *Type?,
                         to:           *Type,
                         any_explicit: bool = false) -> *FunctionDecl? {
        var *fu? = canon_unqual(from)
        var *tq? = canon_unqual(to)
        if fu == &null || tq == &null || (!isa<RecordType>(fu)) {
            return &null
        }

        var cands: [*Decl]
        self._ml.lookup(
            fu,
            DeclName::op_name(TokenKind::KwAs, TokenKind::TkUnknown),
            &cands,
        )

        for var i: usize = 0; i < cands.size(); ++i {
            var *f? = dyn_cast<FunctionDecl>(cands[i])
            if f == &null
                || f->is_poisoned()
                || (!f->is_imported())
                || (f->ffi_explicit && (!any_explicit)) {
                continue
            }

            if f->return_type == &null || unwrap!(f->return_type)->canonical == &null {
                continue
            }

            if canon_has_const(from) && (!f->is_const()) {
                continue
            }

            var *rt? = canon_unqual(unwrap!(f->return_type)->canonical)
            if isa_and_present<CXXLValueRefType>(rt) {
                rt = canon_unqual(cast<CXXLValueRefType>(unwrap!(rt))->referee)
            } else if isa_and_present<CXXRValueRefType>(rt) {
                rt = canon_unqual(cast<CXXRValueRefType>(unwrap!(rt))->referee)
            }

            if rt == tq {
                return f
            }
        }

        return &null
    }

    /// `pattern`, a type written inside the generic record `owner`, IS
    /// `concrete` once `owner`'s parameters read as `args`: `Vector<T>`'s
    /// `-> [T;]` against `[i32;]` through `Vector<i32>`. A structural
    /// match rather than Deduction::substitute, which lives above this file
    /// (it holds a Conversion) and would build types only to compare them.
    priv fn _same_through(self,
                          pattern:  *Type?,
                          concrete: *Type?,
                          owner:    *Decl?,
                          args:     *FrozenList<*Type>) -> bool {
        if pattern == &null || concrete == &null {
            return false
        }

        if pattern == concrete {
            return true
        }

        if !pattern->is_dependent() {
            return false
        }

        if isa<GenericParamType>(pattern) {
            var *g = cast<GenericParamType>(pattern)
            if g->owner != owner || (g->param_index as usize) >= args->size() {
                return false
            }

            return (*args)[g->param_index as usize] == concrete
        }

        if isa<QualifiedType>(pattern) {
            if canon_quals(pattern) != canon_quals(concrete) {
                return false
            }

            return self._same_through(
                canon_unqual(pattern),
                canon_unqual(concrete),
                owner,
                args,
            )
        }

        if isa<PointerType>(pattern) {
            if !isa<PointerType>(concrete)
                || self.tu.is_unsafe_ptr(pattern) != self.tu.is_unsafe_ptr(
                    concrete,
                ) {
                return false
            }

            return self._same_through(
                cast<PointerType>(pattern)->pointee,
                cast<PointerType>(concrete)->pointee,
                owner,
                args,
            )
        }

        if isa<NullableType>(pattern) {
            if !isa<NullableType>(concrete) {
                return false
            }

            return self._same_through(
                cast<NullableType>(pattern)->inner,
                cast<NullableType>(concrete)->inner,
                owner,
                args,
            )
        }

        if isa<RecordType>(pattern) {
            if !isa<RecordType>(concrete) {
                return false
            }

            var *pd? = NameLookup::representative(
                self.tu.pattern_of(self.tu.record_decl(pattern)),
            )

            var *cd? = NameLookup::representative(
                self.tu.pattern_of(self.tu.record_decl(concrete)),
            )

            if pd != cd {
                return false
            }

            var pa = self.tu.record_args(pattern)
            var ca = self.tu.record_args(concrete)
            if pa.size() != ca.size() {
                return false
            }

            for var i: usize = 0; i < pa.size(); ++i {
                if !self._same_through(pa[i], ca[i], owner, args) {
                    return false
                }
            }

            return true
        }

        return false
    }

    /// `to`'s pointee carries every qualifier `from`'s does (quals_fit).
    priv fn _quals_kept(self, fp: *Type, tp: *Type) -> bool {
        return quals_fit(fp, tp)
    }

    /// [conv.qual] over the pointee chains of two pointer types whose own
    /// top-level cv has already been stripped: at every level the target
    /// keeps the source's qualifiers, and a qualifier ADDED at any level but
    /// the first needs `const` on every level above it, which is the rule
    /// that keeps `T** -> const T**` out while letting `T** -> const T*
    /// const*` in. `const_above` is that condition for the level being
    /// compared; the first level always passes it. True when the two chains
    /// meet on one canonical, i.e. the conversion is qualification and
    /// nothing else.
    /// [conv.qual] alone, for `as`: `from` and `to` are pointers that
    /// differ only in pointee qualifiers, and every difference is an addition
    /// the rule allows. The pointers' own top-level cv is ignored: copying
    /// a `const` pointer out is a value copy, not a qualifier lost.
    fn qualification(self, from: *Type, to: *Type) -> bool {
        return self._qual_conv(canon_unqual(from), canon_unqual(to), true)
    }

    priv fn _qual_conv(self, from: *Type?, to: *Type?, const_above: bool) -> bool {
        var *fp? = self.tu.pointee(from)
        var *tp? = self.tu.pointee(to)
        if fp == &null || tp == &null {
            return false
        }

        if self.tu.is_unsafe_ptr(from) != self.tu.is_unsafe_ptr(to) {
            return false
        }

        if !self._quals_kept(fp, tp) {
            return false
        }

        if canon_quals(fp) != canon_quals(tp) && !const_above {
            return false
        }

        var *fpu? = canon_unqual(fp)
        var *tpu? = canon_unqual(tp)
        if self.tu.same_unqual(fpu, tpu) {
            return true
        }

        if self.tu.pointee(fpu) == &null || self.tu.pointee(tpu) == &null {
            return false
        }

        return self._qual_conv(fpu, tpu, const_above && canon_has_const(tp))
    }

    /// Reference binding, C++'s ranking where Kairo can see it:
    ///
    ///   `T&` / `const T&` <- T         Exact (binding is an identity, not a conversion)
    ///   `T&`              <- const T   None  (drops const)
    ///   `const T&`        <- U, U->T   Converted (binds a temporary)
    ///   `B&` / `const B&` <- D, D:B    Converted (derived-to-base)
    ///   `T&&`             <- T / U->T  Converted
    ///
    /// The referee's cv is read off the referee (`const T&` is
    /// cxx_lref(qualified(CONST, T))); the source's is its own top-level cv,
    /// or its referee's when the source is itself a reference.
    ///
    /// Rvalue references rank Converted, never Exact: Conversion sees types,
    /// not value categories, so the C++ tiebreak that sends an lvalue to
    /// `const T&` and a temporary to `T&&` cannot be expressed here. Ranking
    /// `&&` lower makes a `(const T&, T&&)` overload pair resolve to the
    /// const& one for every argument (a copy where C++ would move, but
    /// never an ambiguity).
    priv fn _bind_ref(self, from: *Type, to: *Type) -> ImplicitRank {
        var *src = from
        if isa<CXXLValueRefType>(from) {
            src = cast<CXXLValueRefType>(from)->referee
        } else if isa<CXXRValueRefType>(from) {
            src = cast<CXXRValueRefType>(from)->referee
        }

        // An atomic is read for its value, so what binds is the temporary
        // that read makes, never the place.
        var *dst = if (isa<CXXRValueRefType>(to)) => (cast<CXXRValueRefType>(to)->referee)
                   else => cast<CXXLValueRefType>(to)->referee
        if canon_has_atomic(src) != canon_has_atomic(dst) {
            var temp = canon_has_atomic(src) && (isa<CXXRValueRefType>(to) || canon_has_const(dst))
            return if (temp
                       && self.implicit(
                           canon_unqual(src),
                           canon_unqual(dst),
                       ) != ImplicitRank::None) => (ImplicitRank::Converted)
                   else => ImplicitRank::None
        }

        var sq = canon_quals(src)
        src = unwrap!(canon_unqual(src))

        if isa<CXXRValueRefType>(to) {
            var *rr = cast<CXXRValueRefType>(to)->referee
            if (sq & ~canon_quals(rr)) != 0 {
                return ImplicitRank::None
            }

            var *rru? = canon_unqual(rr)
            if self.tu.same_unqual(src, rru) || self.implicit(src, rru) != ImplicitRank::None {
                return ImplicitRank::Converted
            }

            return ImplicitRank::None
        }

        var *referee = cast<CXXLValueRefType>(to)->referee
        // A plain `T&` (or `volatile T&`) from a more-qualified lvalue: the
        // binding would drop a qualifier.
        if (sq & ~canon_quals(referee)) != 0 {
            return ImplicitRank::None
        }

        var *ru? = canon_unqual(referee)
        if self.tu.same_unqual(src, ru) {
            return ImplicitRank::Exact
        }

        var *fd? = self.tu.record_decl(src)
        var *td? = self.tu.record_decl(ru)
        if fd != &null && td != &null && fd != td && Substitution(self.sc).derives_from(src, ru) {
            return ImplicitRank::Converted
        }

        if canon_has_const(referee) && self.implicit(src, ru) != ImplicitRank::None {
            return ImplicitRank::Converted
        }

        return ImplicitRank::None
    }

    /// # reference binding at an argument ([over.ics.ref])

    /// Binding an ARGUMENT of known value category to `to`, a C++ reference
    /// parameter. [over.ics.ref] reduced to what Kairo has:
    ///
    ///   `T&`        a non-const LVALUE of T                   Exact
    ///   `const T&`  any lvalue or rvalue of T                 Exact
    ///   `T&&`       an RVALUE (prvalue or xvalue) of T        Exact
    ///
    /// and outside that table, today's ranking on the referee: a derived
    /// class binds the base subobject at Converted under the same category
    /// rule, and a value that only CONVERTS to T binds a temporary at
    /// Converted, viable for `const T&` and `T&&` whatever its category,
    /// never for a plain `T&`.
    ///
    /// Only an argument site knows the category. implicit() (returns,
    /// initializers, the post-selection re-check) keeps the category-blind
    /// _bind_ref, which accepts everything this accepts.
    fn ref_binding(self,
                   to:         *Type?,
                   cat:        Expr::ValueCategory,
                   from_const: bool,
                   rel:        RefRel) -> ImplicitRank {
        if rel == RefRel::None {
            return ImplicitRank::None
        }

        var rvalue = cat == Expr::ValueCategory::RValue || cat == Expr::ValueCategory::XValue
        var lvalue = cat == Expr::ValueCategory::LValue
        var exact  = rel == RefRel::Same

        if isa_and_present<CXXRValueRefType>(to) {
            if rel == RefRel::Converts { // a temporary is an rvalue.
                return ImplicitRank::Converted
            }

            if !rvalue {
                return ImplicitRank::None
            }

            return if (exact) => (ImplicitRank::Exact) else => ImplicitRank::Converted
        }

        if !isa_and_present<CXXLValueRefType>(to) {
            return ImplicitRank::None
        }

        if canon_has_const(cast<CXXLValueRefType>(unwrap!(to))->referee) {
            return if (exact) => (ImplicitRank::Exact) else => ImplicitRank::Converted
        }

        // Plain `T&`: a modifiable lvalue, and never a temporary.
        if !lvalue || from_const || rel == RefRel::Converts {
            return ImplicitRank::None
        }

        return if (exact) => (ImplicitRank::Exact) else => ImplicitRank::Converted
    }

    /// `src` (a value type) against `referee`, cv of both ignored: the
    /// relation is between the objects, and whether the binding may drop a
    /// qualifier is ref_binding's question (its `from_const`). An atomic and
    /// a plain T are never one object: the atomic's value converts.
    fn ref_rel(self, src: *Type?, referee: *Type?) -> RefRel {
        if src == &null || referee == &null {
            return RefRel::None
        }

        var *su? = canon_unqual(src)
        var *ru? = canon_unqual(referee)
        if canon_has_atomic(src) != canon_has_atomic(referee) {
            return if (canon_has_atomic(src)
                       && self.implicit(su, ru) != ImplicitRank::None) => (RefRel::Converts)
                   else => RefRel::None
        }

        if self.tu.same_unqual(su, ru) || self.binds_runtime_param(su, ru) {
            return RefRel::Same
        }

        var *fd? = self.tu.record_decl(su)
        var *td? = self.tu.record_decl(ru)
        if fd != &null && td != &null && fd != td && Substitution(self.sc).derives_from(su, ru) {
            return RefRel::Derived
        }

        if self.implicit(su, ru) != ImplicitRank::None {
            return RefRel::Converts
        }

        return RefRel::None
    }

    /// A runtime-array parameter `to` takes a fixed or a runtime array of
    /// its element type; the callee checks the length at entry. Only a
    /// parameter: a declaration's initializer needs `as`.
    fn binds_runtime_param(self, from: *Type?, to: *Type?) -> bool {
        var *ta? = dyn_cast_if_present<FixedArrayType>(canon_unqual(to))
        var *fa? = dyn_cast_if_present<FixedArrayType>(canon_unqual(from))
        return ta != &null
            && fa != &null
            && ta->runtime_extent
            && !fa->is_incomplete
            && fa->extent_param == &null
            && canon_has_atomic(ta->element) == canon_has_atomic(fa->element)
            && self.tu.same_unqual(
                canon_unqual(ta->element),
                canon_unqual(fa->element),
            )
    }

    /// implicit() for an ARGUMENT whose category is known: a reference
    /// parameter goes through ref_binding, anything else is unchanged.
    fn implicit_arg(self,
                    from:       *Type?,
                    to:         *Type?,
                    cat:        Expr::ValueCategory,
                    from_const: bool) -> ImplicitRank {
        if from == &null || to == &null {
            return ImplicitRank::None
        }

        var to_l = isa<CXXLValueRefType>(to)
        var to_r = isa<CXXRValueRefType>(to)
        if !to_l && !to_r {
            if self.binds_runtime_param(from, to) {
                return ImplicitRank::Exact
            }

            return self.implicit(from, to)
        }

        // A reference-typed argument's value is its referee, and a const
        // one (by its own top-level cv or its referee's) is const
        // whatever its arm said.
        var *src? = from
        if isa<CXXLValueRefType>(from) {
            src = cast<CXXLValueRefType>(from)->referee
        } else if isa<CXXRValueRefType>(from) {
            src = cast<CXXRValueRefType>(from)->referee
        }

        var c = from_const || canon_has_const(src)
        var *referee = if (to_l) => (cast<CXXLValueRefType>(to)->referee)
                       else => cast<CXXRValueRefType>(to)->referee
        return self.ref_binding(to, cat, c, self.ref_rel(src, referee))
    }

    /// The conversion of `from` to the nullable `to` is the wrap alone: `to`
    /// holds a `from` (cv and a C++ reference read through). It builds a new
    /// value out of the old one, where the identity, a view and a conversion
    /// operator read theirs in place.
    fn wraps(self, from: *Type?, to: *Type?) -> bool {
        var *inner? = self.tu.nullable_inner(to)
        return inner != &null && self.implicit(from, inner) == ImplicitRank::Exact
    }

    fn convertible(self, from: *Type, to: *Type?) -> bool {
        return self.implicit(from, to) != ImplicitRank::None
    }

    /// Branch join for if/match/try: the type both sides convert to, or null.
    /// The join is a prvalue, so it carries no top-level cv: `const i32` and
    /// `i32` join to `i32`.
    fn join(self, a: *Type?, b: *Type?) -> *Type? {
        if a == &null {
            return canon_unqual(b)
        }

        if b == &null {
            return canon_unqual(a)
        }

        var *au? = canon_unqual(a)
        var *bu? = canon_unqual(b)
        if au == bu || canon_unqual(self.unified(au)) == canon_unqual(self.unified(bu)) {
            return au
        }

        if self.tu.is_never(au) {
            return bu
        }

        if self.tu.is_never(bu) {
            return au
        }

        // The language's lattice only: an arm is not converted by a user's
        // `@implicit op as` toward a type nobody wrote.
        var ab = self.implicit_builtin(au, bu)
        var ba = self.implicit_builtin(bu, au)
        if ab != ImplicitRank::None && ba == ImplicitRank::None {
            return bu
        }

        if ba != ImplicitRank::None && ab == ImplicitRank::None {
            return au
        }

        return &null // neither or both: the caller errors (both = a W-cycle, invariant 2).
    }
}
