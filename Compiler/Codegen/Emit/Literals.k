/// --- The Kairo Project ---------------------- Codegen/Emit/Literals.k --- ///
///
///   EmitIR, part: literals and initializers. Integer, floating and string
///   literals in the C++ spelling that keeps their exact value and type,
///   initializer lists, named and anonymous initializers, and variant
///   construction.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "clang/Basic/TokenKinds.h"
ffi "c++" import "vector"

import AST::ASTSupport::{
    FrozenList,
    create_empty_frozen_list,
}
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::DeclFacts::{
    decl_bases,
    decl_fields,
    decl_pattern,
    decl_stored_fields,
    record_keeps_unset,
}
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::LowerTargets
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    AssocType,
    BuiltinKind,
    BuiltinType,
    RecordType,
    builtin_info,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    AdtCtorForm,
    EnumDecl,
    FieldDecl,
    FieldFold,
    StructDecl,
}
import AST::Node::Expressions::{
    AnonInitializerExpr,
    InitField,
    InitListExpr,
    NamedInitializerExpr,
    ParenExpr,
    UnaryOperatorExpr,
    VariantInitExpr,
    raw_ordered,
}
import AST::Node::PrimaryExpressions::{
    FloatingLiteralExpr,
    IntegerLiteralExpr,
    StringLiteralExpr,
}
import AST::Node::Types::{
    FixedArrayType,
    GenericParamType,
    NullableType,
    PointerType,
}
import AST::PrimitiveLimits::{
    PrimLimit,
    PrimitiveLimits,
}
import AST::ZeroSized::{
    ZstFieldForm,
    ZstVerdict,
    zst_array_form,
    zst_field_form,
    zst_verdict,
}
import Codegen::Emit::Convert
import Codegen::Emit::Decls
import Codegen::Emit::EmitIR::EmitIR
import Codegen::Emit::Lanes
import Codegen::Spell::Spell::Speller
import Lexer::Immediate::Immediate
import Location::SourceRange::SourceRange
import Native::Shims::{
    bf16_literal_bits,
    f32_literal_exact,
    f8_literal_bits,
}
import Sema::Foreign::MacroConst::CTypes::{
    CIntType,
    CRank,
}
import Sema::Type::Conversion::{
    LiteralRound,
    round_literal_at,
}
import Support::Escape::c_string_literal
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

extend EmitIR {
    /// What reaches here is the BYTE literal StringLowering or FStringLowering
    /// minted, typed as a pointer, spelled from its decoded bytes. Octal for
    /// every byte outside printable ASCII: C++'s `\x` is greedy, octal is not.
    prot fn _string(self, n: *StringLiteralExpr) {
        if n->is_format() {
            self._ice(n->range, "EmitIR: f-string; FStringLowering owns it")
        }

        if n->has_next() {
            self._ice(
                n->range,
                "EmitIR: multi-part string literal; StringLowering owns it",
            )
        }

        var *c? = canon_unqual(n->type_)
        if c == &null || c->kind != TypeKind::PointerType {
            self._ice(
                n->range,
                "EmitIR: string literal typed `string`; StringLowering owns it",
            )
        }

        if n->imm == &null || !n->imm->has_owned_text() {
            self._ice(
                n->range,
                "EmitIR: byte literal with no minted bytes; LowerSynth::bytes_literal owns it",
            )
        }

        var unsafe *p  = n->imm->owned_ptr
        var        len = (n->imm->owned_len as usize)
        // Read at compile time (Compiler/Spec/Eval.md#strings-at-compile-time): the bytes as template
        // arguments of `__kairo_estr`, a `const unsigned char` array with the
        // NUL appended, which needs no cast to reach the string's `data`.
        // A string literal of the two-word library: the bytes member of its
        // read-only object, which InterfaceEmitter defined at global scope
        // ahead of every body (EmitPlan::big_strs collected it).
        if n->lit_header {
            self._cg->out()->spell(
                n->range,
                "::" + LowerTargets::lit_str(
                    LowerTargets::eval_str_hash(p, len),
                    len,
                ) + "." + LowerTargets::lit_str_bytes(),
            )

            return
        }

        if n->const_eval {
            // A long one is a named array instead (Compiler/Spec/Eval.md#value-nodes), which
            // InterfaceEmitter defined at global scope ahead of every body
            // (EmitPlan::big_strs collected it from this body).
            if len > LowerTargets::eval_str_inline_max() {
                self._cg->out()->spell(
                    n->range,
                    "::" + LowerTargets::eval_str_hashed(
                        LowerTargets::eval_str_hash(p, len),
                        len,
                    ),
                )

                return
            }

            var t = "::" + LowerTargets::eval_str() + "<"
            for var i: usize = 0; i < len; ++i {
                if i > 0 {
                    t += ", "
                }

                t += f"{(p[i] as u32)}"
            }

            t += ">"
            self._cg->out()->spell(n->range, t)
            return
        }

        var s     = c_string_literal(p, len)
        var cxx_v = s.copy()
        self._cg->out()->create_str(n->token, &cxx_v)
    }

    /// Same rule for a numeric constant: a minted IntData carries no source
    /// body, so it is spelled from its value instead of borrowed.
    ///
    /// The table is the owning file's too. Reading this TU's instead found
    /// some other IntData (or none) for a foreign inline body's minted
    /// constant, and the fallback below then borrowed whatever bytes the
    /// token's range covered: `"true"` came out as a numeric constant.
    ///
    /// A SUFFIXED literal is spelled exactly typed, `static_cast<T>(v)`: the
    /// suffix is a declaration (`1u8` is a u8 wherever it stands), and C++
    /// re-reads a bare `1` as an int: an overload set, a deduced template
    /// argument or `auto` then picks a different entity than Sema did.
    /// So is a literal Sema marked cxx_exact, an argument of an overloaded
    /// call: `m[0]` over `op [] (usize)` and `op [] (bool)` is ambiguous to
    /// clang, where Kairo admits no integer to the `bool`.
    ///
    /// The others borrow their bytes unless C++ cannot read them: a `_`
    /// separator (a user-defined-literal suffix to clang), the `0o` prefix
    /// (C++ octal is a bare leading 0), or a top-bit value (too large for a
    /// signed literal; ULL). Those are respelled from the value, untyped, so
    /// the contextual type still converts them where it did.
    ///
    /// A value of 2^64 or more is never borrowed either: C++ has no integer
    /// literal wider than unsigned long long, so clang rejects the bytes
    /// whatever the target type. _lit_text builds it from its 64-bit limbs.
    ///
    /// A literal Sema typed at a float (`var h: f16 = 65519`, `5f32`, a
    /// 200-bit literal at f256) is spelled as a float literal of that type
    /// from its exact hex text, so it is rounded once, silently, as a float
    /// literal is: an int clang converts warns when the value changes (65519
    /// is 65504 at f16), and has no carrier past 128 bits.
    /// `-0` at a float is -0.0: the literal is typed before the minus.
    prot fn _int_lit(self, n: *IntegerLiteralExpr) {
        var t  = n->token
        var fk = self._int_lit_float_kind(n)
        if fk != BuiltinKind::COUNT {
            // `0x<limbs>p0` with its leading zero digits dropped: `0xffefp0`.
            var hex       = n->imm->float_text()
            var z:  usize = 2
            while z + 1 < hex.size()
                && hex.data()[z] == ('0' as u8)
                && hex.data()[z + 1] != ('p' as u8) {
                z += 1
            }

            var digits = "0x" + hex[z..hex.size()].copy()
            self._float_text_at(t.range, n->type_, fk, &digits, n->wide_bits)
            return
        }

        // A C macro use: its token is the `NAME!` marker, whose imm is no
        // payload, so the value is the node's own (_c_macro_int_lit). At a
        // float it took the path above: its slot holds the magnitude.
        if n->foreign != u32::MAX {
            self._c_macro_int_lit(n)
            return
        }

        if n->is_big() || n->get_value_hi() != 0 {
            if n->type_ == &null {
                self._ice(
                    t.range,
                    "EmitIR: untyped wide integer literal reached codegen; ExprTyper gate failure",
                )
            }

            self._cg->out()->spell(t.range, self._lit_text(n, false))
            return
        }

        // A literal from a macro body (or a literal macro argument) is a
        // wrapped token: its imm is the expansion record and its range the
        // invocation, so neither indexes the payload nor covers the digits
        // (`seven!()` borrowed as a numeric constant). The node's own imm,
        // attached from the writing file's table at parse, is the payload;
        // the digits are spelled from the value.
        var wrapped = (t.kind as u32) == (TokenKind::TkMacroExpand as u32)
        var d: unsafe *Immediate::IntData = &null
        if wrapped {
            d = n->imm
        } else {
            var *tbl? = self._cg->ctx->tcm->get_imm_table_for_fid(
                self._owning_fid(),
            )

            if tbl == &null {
                self._ice(
                    t.range,
                    "EmitIR: no immediate table for the file that owns this body",
                )
            }

            d = unwrap!(tbl)->get<Immediate::IntData>(t.imm)
        }

        if d == &null && wrapped {
            self._ice(
                t.range,
                "EmitIR: a macro-expanded integer literal has no immediate data",
            )
        }

        if d == &null {
            self._cg->out()->synth(t, clang::tok::numeric_constant)
            return
        }

        // A literal Sema typed `byte` from context is an `enum class`
        // in C++, which no int converts to implicitly: it takes the explicit
        // cast spelling `0xFF as byte` gets, or clang rejects the init.
        var is_byte = false
        if n->type_ != &null {
            var *bc? = canon_unqual(n->type_)
            if bc != &null && isa<BuiltinType>(bc) {
                is_byte = cast<BuiltinType>(bc)->builtin == BuiltinKind::Byte
            }
        }

        // A Kairo suffix (`0xFFu8`).
        var suffixed = d->has_flag(Immediate::IntFlags::HasSuffix) || is_byte || n->cxx_exact
        if suffixed && n->type_ != &null {
            self._cg->out()->spell(
                t.range,
                self._int_text(n->type_, 0, d->value_lo, false),
            )

            return
        }

        if wrapped
            || !d->body.is_valid()
            || suffixed
            || d->value_lo >> 63 != 0
            || !self._int_bytes_are_cxx(d) {
            var cxx_v = self._int_text(&null, 0, d->value_lo, false)
            self._cg->out()->create_int(t.range, &cxx_v)
            return
        }

        self._cg->out()->synth(t, clang::tok::numeric_constant)
    }

    /// The float an integer literal is typed at when the literal carries its
    /// payload, else COUNT. Every float kind: _float_text_at reads the hex
    /// text for the f8 / f256 / f512 classes too, and an int handed to their
    /// constructors is capped at 128 bits.
    priv fn _int_lit_float_kind(self, n: *IntegerLiteralExpr) -> BuiltinKind {
        if n->imm == &null || n->type_ == &null {
            return BuiltinKind::COUNT
        }

        var *c? = canon_unqual(n->type_)
        if c == &null || !isa<BuiltinType>(c) {
            return BuiltinKind::COUNT
        }

        var k = cast<BuiltinType>(unwrap!(c))->builtin
        if builtin_info(k)->is_float() {
            return k
        }

        return BuiltinKind::COUNT
    }

    /// A C macro use (`NAME!`), always exactly typed: its value at the type
    /// Sema gave it (_c_macro_text).
    priv fn _c_macro_int_lit(self, n: *IntegerLiteralExpr) {
        if n->type_ == &null || n->imm == &null || n->is_big() {
            self._ice(
                n->token.range,
                "EmitIR: a C macro literal reached codegen untyped or without a value",
            )
        }

        self._cg->out()->spell(n->token.range, self._c_macro_text(n, false))
    }

    /// The text of a C macro use, negated when `neg` (a negative value is
    /// `(-L)` around its magnitude, which _negated_int_lit hands here whole:
    /// INT_MIN's magnitude cast to int first is INT_MIN again, and its
    /// negation overflows). Where the type is the macro's own Kairo kind and
    /// its C type is an integer alias (`long long` on LP64, `long` on LLP64:
    /// is_int_alias), the cast is spelled from its C rank, not from the kind:
    /// a C `1LL` is `static_cast<signed long long>(1)`, so clang binds the
    /// `f(long long)` overload Sema picked for it and not `f(long)`.
    priv fn _c_macro_text(self, n: *IntegerLiteralExpr, neg: bool) -> string {
        var hi  = n->get_value_hi()
        var lo  = n->get_value_lo()
        var *c? = canon_unqual(n->type_)
        if n->c_alias && n->c_rank != 255 && c != &null && isa<BuiltinType>(c) {
            var *info = cast<BuiltinType>(c)->info()
            if (cast<BuiltinType>(c)->builtin as u8) == n->pinned_kind && info->is_integer() {
                var ct = CIntType()
                ct.bits      = info->bits as u32
                ct.is_signed = info->is_signed()
                ct.rank      = n->c_rank as CRank
                var v = self._int_text(&null, hi, lo, neg)
                return f"(static_cast<{ct.keywords(true)}>({v}))"
            }
        }

        return self._int_text(n->type_, hi, lo, neg)
    }

    /// Whether a literal's own bytes are a C++ integer literal: no `_`
    /// separator and no `0o` prefix. Hex and binary prefixes are C++'s too.
    priv fn _int_bytes_are_cxx(self, d: unsafe *Immediate::IntData) -> bool {
        var *sm  = self._cg->ctx->sm
        var body = sm->get_text(d->body)
        for var i: usize = 0; i < body.size(); ++i {
            if body.data()[i] == ('_' as u8) {
                return false
            }
        }

        if d->has_flag(Immediate::IntFlags::HasPrefix) && d->prefix.is_valid() {
            var pre = sm->get_text(d->prefix)
            if pre.size() == 2 && (pre.data()[1] == ('o' as u8) || pre.data()[1] == ('O' as u8)) {
                return false
            }
        }

        return true
    }

    /// The C++ for the typed literal `n` (negated when `neg`): _int_text's
    /// spelling up to 128 bits. A wider one (`is_big`, the magnitude in
    /// limbs) is composed limb by limb in the unsigned type of its width,
    /// negated there, and cast to its type: the unsigned wrap is the signed
    /// value, and `i512::MIN`'s magnitude has no positive signed form to
    /// negate.
    prot fn _lit_text(self, n: *IntegerLiteralExpr, neg: bool) -> string {
        if n->foreign != u32::MAX {
            return self._c_macro_text(n, neg)
        }

        if !n->is_big() {
            return self._int_text(
                n->type_,
                n->get_value_hi(),
                n->get_value_lo(),
                neg,
            )
        }

        var bits: usize = 0
        var *c?         = canon_unqual(n->type_)
        if c != &null && isa<BuiltinType>(c) {
            var *info = cast<BuiltinType>(c)->info()
            if info->is_integer() {
                bits = info->bits as usize
            }
        }

        if bits <= 128 || n->imm->big == &null {
            self._ice(
                n->range,
                "EmitIR: an integer literal wider than 128 bits is not typed as a wide integer",
            )
        }

        var *big  = unwrap!(n->imm->big)
        var ukind = if (bits > 256) => (BuiltinKind::U512) else => BuiltinKind::U256
        var u     = builtin_info(ukind)->cxx.copy()
        var top   = big->limbs.size()
        while top > 1 && big->limbs[top - 1] == 0 {
            --top
        }

        var head: u64 = if (top == 0) => (0 as u64) else => big->limbs[top - 1]
        var v         = "static_cast<" + u + f">({head}ULL)"
        // multiplication, not `<<`: spell() fuses `<<` only after `operator`
        for var i = top; i > 1; --i {
            var limb: u64 = big->limbs[i - 2]
            v = "(" + v + f") * 4294967296ULL * 4294967296ULL + {limb}ULL"
        }

        if neg {
            v = "static_cast<" + u + ">(0) - (" + v + ")"
        }

        return f"(static_cast<{self._spell._type(n->type_)}>({v}))"
    }

    /// The C++ for the integer `hi:lo` (negated when `neg`), cast to `ty`
    /// when one is given. Every piece is a literal C++ reads at its full
    /// width: a magnitude of 2^64 or more is composed in `unsigned
    /// __int128` (multiplication, not `<<`: spell() fuses `<<` only after
    /// `operator`), and a negative one is negated where that cannot
    /// overflow: `-2^63` as `(-9223372036854775807LL - 1)`, anything wider
    /// in the unsigned 128-bit type, whose wrap the cast turns back into the
    /// signed value. Negating the magnitude in the target type instead is
    /// the signed overflow clang reported for the i128 minimum.
    prot fn _int_text(self, ty: *Type?, hi: u64, lo: u64, neg: bool) -> string {
        var one: u64 = 1
        var top      = one << 63
        var v        = ""
        var wide     = builtin_info(BuiltinKind::U128)->cxx.copy()
        // A signed target wider than 128 bits: the unsigned 128-bit wrap below
        // would zero-extend into it, so the magnitude is cast first and negated
        // in the target, which cannot overflow (the magnitude is under 2^128).
        if neg && ty != &null && (hi != 0 || lo >> 63 != 0) {
            var *c? = canon_unqual(ty)
            if c != &null && isa<BuiltinType>(c) {
                var *info = cast<BuiltinType>(c)->info()
                if info->is_integer() && info->is_signed() && info->bits > 128 {
                    return "(-" + self._int_text(ty, hi, lo, false) + ")"
                }
            }
        }

        if hi != 0 {
            v = "static_cast<" + wide + f">({hi}ULL) * 4294967296ULL * 4294967296ULL + {lo}ULL"
            if neg {
                v = "static_cast<" + wide + ">(0) - (" + v + ")"
            }
        } else if neg {
            if lo < top {
                v = f"-{lo}"
            } else if lo == top {
                v = "(-9223372036854775807LL - 1)"
            } else {
                v = "static_cast<" + wide + f">(0) - {lo}ULL"
            }
        } else {
            v = f"{lo}"
            if lo >> 63 != 0 {
                v += "ULL"
            }
        }

        if ty == &null {
            return v
        }

        return f"(static_cast<{self._spell._type(ty)}>({v}))"
    }

    /// `-L` for an integer literal L that is suffixed, cxx_exact or 2^63 or
    /// more: the negated value itself, exactly typed, instead of a negation
    /// C++ does in its own type. `-128i8` negated after the cast is the int
    /// 128, and initializing an i8 with it is a constant-conversion warning;
    /// the i64 and i128 minimums overflow outright. Null when `n` is not
    /// that.
    prot fn _negated_int_lit(self, n: *UnaryOperatorExpr) -> *IntegerLiteralExpr? {
        if !n->is_prefix() || n->op_token.kind != TokenKind::OpMinus {
            return &null
        }

        var *opnd = n->operand
        while !is_null_addr(opnd) && isa<ParenExpr>(opnd) {
            opnd = cast<ParenExpr>(opnd)->inner
        }

        if is_null_addr(opnd) || !isa<IntegerLiteralExpr>(opnd) {
            return &null
        }

        var *lit = cast<IntegerLiteralExpr>(opnd)
        if lit->imm == &null || lit->type_ == &null {
            return &null
        }

        var *c? = canon_unqual(lit->type_)
        if c == &null || !isa<BuiltinType>(c) {
            return &null
        }

        var *info = cast<BuiltinType>(c)->info()
        if !info->is_integer() || !info->is_signed() {
            return &null
        }

        // a C macro use is exactly typed with no suffix flag, and a negative
        // one is `(-L)` around its magnitude: INT_MIN's is 2^31 at int
        if lit->has_suffix()
            || lit->cxx_exact
            || lit->foreign != u32::MAX
            || lit->is_big()
            || lit->get_value_hi() != 0
            || lit->get_value_lo() >> 63 != 0 {
            return lit
        }

        return &null
    }

    /// A float literal, spelled so clang parses it AT its Kairo type: the
    /// source digits (separators dropped) with the C++ suffix of that type.
    /// The decimal text is re-read, never printed from value_ieee, so the
    /// rounding is clang's correctly-rounded one per format. The borrowed
    /// bytes of `1.5f32` give "invalid suffix 'f32'", and an unsuffixed
    /// `var q: f128 = 0.1` is the double 0.1 widened, 0.10000000000000000555.
    ///
    ///   f16 `f16`, f32 `f`, f64 none, f80 `L`, f128 `Q`
    ///   bf16 has no literal suffix: its value, rounded here (_bf16_lit).
    ///   f256 / f512 are library classes: their encoding (_wide_float_lit).
    ///   f8* are library classes too: their encoding, rounded here (_f8_lit).
    ///
    /// An unsuffixed f64 literal with no separator keeps its own bytes.
    prot fn _float_lit(self, n: *FloatingLiteralExpr) {
        var t = n->token
        // A primitive's limit (`f32::MAX`, `f64::NAN`): no digits behind it.
        if n->limit != (0 as u8) {
            var *c0? = canon_unqual(n->type_)
            if c0 == &null || !isa<BuiltinType>(c0) {
                self._ice(
                    t.range,
                    "EmitIR: a primitive limit literal is not typed as its builtin",
                )
            }

            var text = PrimitiveLimits::float_cxx(
                cast<BuiltinType>(unwrap!(c0))->builtin,
                n->limit as PrimLimit,
            )

            if text == "" {
                self._ice(
                    t.range,
                    "EmitIR: a primitive limit literal names no float limit",
                )
            }

            self._cg->out()->spell(t.range, text)
            return
        }

        // A macro-wrapped literal: payload from the node, digits rebuilt from
        // the body below (never borrowed from the invocation's range), as in
        // _int_lit.
        var wrapped = (t.kind as u32) == (TokenKind::TkMacroExpand as u32)
        var d: unsafe *Immediate::FloatData = &null
        if wrapped {
            d = n->imm
            if d == &null || !d->body.is_valid() {
                self._ice(
                    t.range,
                    "EmitIR: a macro-expanded float literal has no immediate data",
                )
            }
        } else {
            var *tbl? = self._cg->ctx->tcm->get_imm_table_for_fid(
                self._owning_fid(),
            )

            if tbl != &null {
                d = tbl->get<Immediate::FloatData>(t.imm)
            }
        }

        // LowerSynth::float_literal: no digits behind it, the value is all
        if d != &null
            && !wrapped
            && !d->body.is_valid()
            && d->has_flag(Immediate::FloatFlags::IsHex) {
            self._minted_float(t.range, n->type_, d->value_ieee as f64)
            return
        }

        if d == &null || !d->body.is_valid() {
            self._cg->out()->synth(t, clang::tok::numeric_constant)
            return
        }

        var k   = BuiltinKind::COUNT
        var *c? = canon_unqual(n->type_)
        if c != &null && isa<BuiltinType>(c) {
            k = cast<BuiltinType>(c)->builtin
        }

        var sep    = false
        var digits = d->number_text(self._cg->ctx->sm, &sep)

        // Sema already rounded a literal below its type's least magnitude to
        // 0 and said so (SC001W); the backend gets that 0, not digits it
        // would round and warn about again.
        var zero = round_literal_at(digits, k) == LiteralRound::Zero
        if zero {
            digits = "0.0"
        }

        var suffixed = d->has_flag(Immediate::FloatFlags::HasSuffix)
        if !zero
            && !wrapped
            && !suffixed
            && !sep
            && (k == BuiltinKind::F64 || k == BuiltinKind::COUNT) {
            self._cg->out()->synth(t, clang::tok::numeric_constant)
            return
        }

        self._float_text_at(t.range, n->type_, k, &digits, n->wide_bits)
    }

    /// `v` as a hex float of the float type `ty`: an integer mantissa and a
    /// power of two, both exact, so `v` is the value clang reads at any
    /// width that holds it. Negative (-0.0 included) is `(-L)`.
    priv fn _minted_float(self, at: SourceRange, ty: *Type?, v: f64) {
        // the two loops below end only for a finite value
        if !(v - v == 0.0) {
            self._ice(at, "EmitIR: a minted float literal that is not finite")
        }

        var k   = BuiltinKind::COUNT
        var *c? = canon_unqual(ty)
        if c != &null && isa<BuiltinType>(c) {
            k = cast<BuiltinType>(c)->builtin
        }

        var neg     = v < 0.0 || (v == 0.0 && 1.0 / v < 0.0)
        var m       = if (neg) => (-v) else => v
        var e:  i64 = 0
        // a double of 2^64 or more is an even integer: halving it is exact
        while m >= 18446744073709551616.0 {
            m = m / 2.0
            e += 1
        }

        // below 2^53 once it has a fraction, so doubling ends exact
        while ((m as u64) as f64) != m {
            m = m * 2.0
            e -= 1
        }

        var u         = m as u64
        var rev: [u8]
        while u != 0 {
            var nib = (u & 0xF) as u8
            rev.push(
                if (nib < 10) => (('0' as u8) + nib) else => (('a' as u8) + (nib - 10)),
            )

            u = u >> 4
        }

        var digits = "0x"
        if rev.size() == 0 {
            digits.push('0' as u8)
        }

        for var i = rev.size(); i > 0; --i {
            digits.push(rev[i - 1])
        }

        digits += f"p{e}"
        if neg {
            self._cg->out()->spell(at, "(-")
        }

        self._float_text_at(at, ty, k, &digits, &null)
        if neg {
            self._cg->out()->spell(at, ")")
        }
    }

    /// Number text `digits` (FloatData::number_text, or IntData::float_text
    /// for an integer literal typed at a float) spelled as a literal of the
    /// float `k`, so it is rounded once, at that type: with the C++ suffix
    /// of `k`, or through the bf16 / wide / f8 forms below. COUNT and f64
    /// take no suffix. `wide` is the literal's f256 / f512 encoding (wide_bits).
    priv fn _float_text_at(self,
                           at:     SourceRange,
                           ty:     *Type?,
                           k:      BuiltinKind,
                           digits: *string,
                           wide:   *IntegerLiteralExpr?) {
        match k {
            case BuiltinKind::F16 {
                *digits += "f16"
            } case BuiltinKind::F32 {
                *digits += "f"
            } case BuiltinKind::F80 {
                *digits += "L"
            } case BuiltinKind::F128 {
                *digits += "Q"
            } case BuiltinKind::BF16 {
                self._bf16_lit(at, ty, digits)
                return
            } case BuiltinKind::F256 {
                self._wide_float_lit(at, ty, k, wide)
                return
            } case BuiltinKind::F512 {
                self._wide_float_lit(at, ty, k, wide)
                return
            } case BuiltinKind::F8E4M3 {
                self._f8_lit(at, ty, digits, false)
                return
            } case BuiltinKind::F8E5M2 {
                self._f8_lit(at, ty, digits, true)
                return
            }
            default { }
        }

        self._cg->out()->create_int(at, &*digits)
    }

    /// An f256 / f512 literal: no C++ literal has the precision, so it is
    /// the class built from the encoding the typer rounded its digits to
    /// once (LowerSynth::wide_float_bits), `F256::from_bits(<u256>)`: a
    /// constant, with no parse left for run time.
    priv fn _wide_float_lit(self,
                            at:   SourceRange,
                            ty:   *Type?,
                            k:    BuiltinKind,
                            wide: *IntegerLiteralExpr?) {
        var want = if (k == BuiltinKind::F512) => (BuiltinKind::U512) else => BuiltinKind::U256
        if wide == &null || unwrap!(wide)->pinned_kind != (want as u8) {
            self._ice(
                at,
                "EmitIR: an f256 / f512 literal reached codegen without its encoding at its width; ExprTyper gate failure",
            )
        }

        // the class itself, never `const F256`: a literal beside a const
        // operand takes its type, qualifier included
        var text = self._spell.qualifier(canon_unqual(ty)) + "::from_bits("
        text += self._lit_text(unwrap!(wide), false) + ")"
        self._cg->out()->spell(at, text)
    }

    /// A bf16 literal: `static_cast<__bf16>(<digits>f)` when the digits are
    /// exact in f32 (f32_literal_exact), since then the cast is the only
    /// rounding. Otherwise `<digits>f` would round twice, to f32 then to
    /// bf16: a value just past a bf16 tie lands on the tie in f32 and goes
    /// to even, so 3.396177529e38 would be inf, not MAX. Those digits are
    /// rounded once to bf16 at compile time (bf16_literal_bits, APFloat) and
    /// spelled as the f32 hex float of that value,
    /// `static_cast<__bf16>(0x1.fep127f)`; it is exact in f32, so the cast
    /// does not round.
    priv fn _bf16_lit(self, at: SourceRange, ty: *Type?, digits: *string) {
        var exact = false
        unsafe {
            exact = f32_literal_exact(
                unsafe (digits->data() as unsafe *const u8),
                digits->size(),
            )
        }

        if exact {
            *digits += "f"
        } else {
            *digits = self._bf16_hex(at, digits)
        }

        self._cg->out()->spell(at, f"static_cast<{self._spell._type(ty)}>(")
        self._cg->out()->create_int(at, &*digits)
        self._cg->out()->spell(at, ")")
    }

    /// The digits rounded once to bf16, as an f32 hex float literal.
    priv fn _bf16_hex(self, at: SourceRange, digits: *string) -> string {
        var b: i32 = 0
        unsafe {
            b = bf16_literal_bits(
                unsafe (digits->data() as unsafe *const u8),
                digits->size(),
            )
        }

        // Sema rejects a literal that rounds to inf at bf16 (SC075E).
        var e = (b >> 7) & 0xFF
        if b < 0 || e == 0xFF {
            self._ice(
                at,
                "EmitIR: a bf16 literal whose digits APFloat does not read or round to inf",
            )
        }

        // e == 0: subnormal or zero, 0x0.<m>p-126.
        var hex          = "0123456789abcdef"
        var m            = (b & 0x7F) << 1
        var text: string = if (b & 0x8000) != 0 => "-0x" else => "0x"
        text += if e == 0 => "0." else => "1."
        text.push(hex.data()[(m >> 4) as usize])
        text.push(hex.data()[(m & 15) as usize])
        var p = if e == 0 => -126 else => e - 127
        text += f"p{p}f"
        return text
    }

    /// An f8e4m3 / f8e5m2 literal: its class's `from_bits(b)`, the
    /// encoding rounded once from the digits at compile time
    /// (f8_literal_bits, APFloat). A double literal, which the class
    /// converts from, would round twice: to f64, then to the format.
    priv fn _f8_lit(self, at: SourceRange, ty: *Type?, digits: *string, e5m2: bool) {
        var b: i32 = 0
        unsafe {
            b = f8_literal_bits(
                unsafe (digits->data() as unsafe *const u8),
                digits->size(),
                e5m2,
            ) as i32
        }

        if b < 0 {
            self._ice(
                at,
                "EmitIR: an f8 literal whose digits APFloat does not read",
            )
        }

        self._cg->out()->spell(at, self._spell._type(ty) + f"::from_bits({b})")
    }

    /// A braced-init-list of array type. `bare` is the declarator form:
    /// `= { a, b }` on a variable, and an array nested directly inside another
    /// (C++ cannot initialize an array element from an array prvalue).
    /// Everywhere else it is the array PRVALUE `::__kairo_array<T, N>{ a, b }`,
    /// alive until the end of the full-expression. Valid C++17; GCC rejects the
    /// decay of one ("taking address of temporary array"), clang does not, and
    /// bodies only ever go through clang.
    prot fn _init_list(self, n: *InitListExpr, bare: bool) {
        if self._lane_init_list(n) {
            return
        }

        if n->type_ == &null {
            self._ice(
                n->range,
                "EmitIR: untyped init list reached codegen; ListLiteralLowering must type it",
            )
        }

        var *c? = canon_unqual(n->type_)
        if c == &null || c->kind != TypeKind::FixedArrayType {
            self._ice(
                n->range,
                "EmitIR: init list that is not an array; the initializer_list constructor form is not written yet",
            )
        }

        var *at   = cast<FixedArrayType>(unwrap!(c))
        var *elem = at->element

        if bare {
            self._cg->out()->spell(n->range, "{")
        } else {
            // An array that may be zero-sized is the class its parameter, local
            // and field hold (zst_array_form), built from its elements.
            if zst_array_form(at) {
                self._cg->out()->spell(n->range, self._spell._type(at) + "{")
            } else {
                var ext = if (at->extent_param != &null) => (self._spell._type(
                              at->extent_param,
                          ))
                          else => f"{at->size_bits}"
                self._cg->out()->spell(
                    n->range,
                    "::" + LowerTargets::array_alias() + "<" + self._spell._type(
                        elem,
                    ) + ", " + ext + ">{",
                )
            }
        }

        // An element array that is a zero-sized class is an argument of the
        // outer class's constructor, and a braced list deduces none. One whose
        // elements are all deferred is built in that constructor too; all of
        // them or none, or one left as an argument would run first.
        var zst  = zst_verdict(elem) == ZstVerdict::Yes
        var late = zst && self._elements_deferred(n)

        // `[x; N]` spells `x` N times: each element is built from it anew
        for var i: usize = 0; i < n->length(); ++i {
            if i > 0 {
                self._cg->out()->spell(n->range, ",")
            }

            var *el = n->elements[if (n->repeat) => (0 as usize) else => i]
            if isa<InitListExpr>(el) {
                if late {
                    self._deferred_value(el, elem)
                } else {
                    self._init_list(cast<InitListExpr>(el), !zst)
                }
            } else {
                self._value(el, elem)
            }
        }

        self._cg->out()->spell(n->range, "}")
    }

    /// Every value of the literal `n`, and of the literals in it, is
    /// deferred (ZstLowering).
    priv fn _elements_deferred(self, n: *InitListExpr) -> bool {
        for var i: usize = 0; i < n->elements.size(); ++i {
            var *el  = n->elements[i]
            var *il? = dyn_cast<InitListExpr>(el)
            var *u?  = dyn_cast<UnaryOperatorExpr>(el)
            var ok = if (il != &null) => (self._elements_deferred(unwrap!(il)))
                       else => u != &null && u->deferred
            if !ok {
                return false
            }
        }

        return n->elements.size() > 0
    }

    /// `T{ .a = x, .b = y }` in storage order. Designated init needs an
    /// aggregate: a struct that declares a constructor is built through its
    /// memberwise constructor instead (_memberwise). A class with one is
    /// never built from braces (InitCheck, SC088E).
    prot fn _init(self, e: *Expr, fields: FrozenList<InitField>) {
        // A dependent initializer whose head X could name is typed with the
        // dependent record (ControlTyping::_init_fields); reaching here
        // untyped AND dependent means that path fell back to unknown.
        if e->type_ == &null && e->is_instantiation_dependent() {
            self._ice_untyped(
                e,
                "EmitIR: dependent initializer reached codegen untyped; ExprTyper's named-initializer path (ControlTyping::type_named_init / _init_fields) left it unknown instead of typing it with the dependent record",
            )
        }

        if e->type_ == &null {
            self._ice_untyped(
                e,
                "EmitIR: untyped initializer reached codegen; ExprTyper gate failure",
            )
        }

        // A prvalue runs its fields in storage order, which is not the
        // order this one's were written in: silently wrong, so never spelled.
        // A borrowed temporary is built in storage of its own instead.
        if raw_ordered(e) {
            var it = self._rt_row.find(e as usize as u64)
            if it == self._rt_row.end() {
                self._ice(
                    e->range,
                    "EmitIR: an initializer built in the order written reached a prvalue position; only a local's declaration and a borrowed temporary build one (_union_local_decl, _raw_temps)",
                )
            }

            self._raw_temp(e, it->second as usize)
            return
        }

        var *c? = canon_unqual(e->type_)
        // `T::Node { }` and `T { }`: ControlTyping admits them with no fields
        // only, through a constructor bound (a `: type` T needs none); C++
        // value-initializes the witness's member type or the instance's T.
        if unwrap!(c)->kind == TypeKind::AssocType || unwrap!(c)->kind == TypeKind::GenericParamType {
            self._cg->out()->spell(e->range, self._spell._type(e->type_) + "{}")
            return
        }

        if unwrap!(c)->kind != TypeKind::RecordType {
            self._ice(e->range, "EmitIR: initializer of a non-record type")
        }

        var *layout? = Speller::layout_of(
            cast<RecordType>(unwrap!(c))->decl,
            self._cg->instances,
        )

        // a record that leaves a field unset is no aggregate either: its
        // C++ class declares the reserved constructor (_unset_ctors)
        var keeps_unset = record_keeps_unset(layout)
        if self._spell.declares_ctor(layout) || keeps_unset {
            if !keeps_unset && !isa_and_present<StructDecl>(layout) {
                self._ice(
                    e->range,
                    "EmitIR: initializer on a class with a constructor; InitCheck refuses it (SC088E)",
                )
            }

            self._memberwise(e, fields, unwrap!(layout))
            return
        }

        // The order the class declares its members in, which is the order
        // the record stores them: C++ designated initializers may not
        // reorder.
        var lfields = decl_stored_fields(layout)
        // A specialization that serves some instances keeps a field unset:
        // that class has no aggregate form, so it builds through its
        // reserved ctor and takes the written fields in written order.
        var ty  = self._spell._type(e->type_)
        var dep = Speller::dependent_unset(e->type_, self._cg->instances)
        if dep {
            var r = LowerTargets::raw_flags_var() + "r"
            var u = "typename " + ty.copy() + "::" + LowerTargets::unset_ctor_tag() + "{}"
            var b = "[&]() -> " + ty.copy() + " { if constexpr (" + self._spell.has_unset_ctor(
                ty,
            ) + ") { "
            self._cg->out()->spell(
                e->range,
                b + ty.copy() + " " + r.copy() + "(" + u + "); ",
            )

            for var i: usize = 0; i < fields.size(); ++i {
                var *f    = fields.get(i)
                var fname = self._spell.tok_name(f->name, self._owning_fid())
                for var fi: usize = 0; fi < lfields.size(); ++fi {
                    if !is_null_addr(lfields[fi]) && self._spell.leaf(lfields[fi]) == fname {
                        self._cg->out()->spell(
                            f->range,
                            r.copy() + "." + fname + " = ",
                        )

                        self._field_init(f, lfields[fi])
                        self._cg->out()->spell(f->range, "; ")
                    }
                }
            }

            self._cg->out()->spell(
                e->range,
                "return " + r + "; } else { return ",
            )
        }

        self._cg->out()->spell(e->range, ty + "{")
        var first = true
        for var fi: usize = 0; fi < lfields.size(); ++fi {
            var *fd = lfields[fi]
            if is_null_addr(fd) {
                continue
            }

            var fname = self._spell.leaf(fd)
            // left out, and its argument keeps a part unset: `{}` would
            // reach a default constructor that is not there
            var part = self._spell.unset_part(c, fd)
            if part.size() > 0 && self._named_field(fields, fname) == &null {
                self._cg->out()->spell(
                    e->range,
                    (if (first) => ("") else => ",") + "." + fname + " = " + part,
                )

                first = false
                continue
            }

            for var i: usize = 0; i < fields.size(); ++i {
                var *f = fields.get(i)
                if self._spell.tok_name(f->name, self._owning_fid()) != fname {
                    continue
                }

                if !first {
                    self._cg->out()->spell(f->range, ",")
                }

                first = false
                self._cg->out()->spell(f->range, "." + fname + " =")
                self._field_init(f, fd)
            }
        }

        self._cg->out()->spell(e->range, if (dep) => ("}; } }()") else => "}")
    }

    /// The value written field `f` gives field `fd`. An array member takes
    /// bare braces, as a declarator does (_var_decl): C++ cannot initialize
    /// one from the `__kairo_array<T, N>{...}` prvalue _value would spell.
    priv fn _field_init(self, f: *InitField, fd: *FieldDecl) {
        var fc: *Type? = null
        if fd->type_ != &null && unwrap!(fd->type_)->canonical != &null {
            fc = canon_unqual(unwrap!(fd->type_)->canonical)
        }

        var *il? = dyn_cast_if_present<InitListExpr>(f->value)
        if il != &null && fc != &null && fc->kind == TypeKind::FixedArrayType {
            self._init_list(il, true)
        } else {
            self._field_value(f->value, fd->type_, fd)
        }
    }

    /// The statement that builds `init`, the initializer of a local, at
    /// `obj`, storage with no object in it, part by part and each part in
    /// place (Expressions::raw_ordered): its flags (_raw_parts), then the
    /// build, one expression, so every temporary its fields make lives to
    /// the end of the declaration, as in any other initializer. A prvalue
    /// cannot do this: C++ runs a designated initializer in declaration
    /// order.
    ///
    ///   { bool __k_b[3];
    ///     (::new (<&obj.b>, ::__kairo_ulp{}) (__typeof__(obj.b))(f()),
    ///      __k_b[0] = true, (void)::__kairo_urg{<&obj.b>, &::__kairo_ur_drop<__typeof__(obj.b)>, &__k_b[0]},
    ///      ::new (<&obj.a>, ::__kairo_ulp{}) (__typeof__(obj.a))(g()),
    ///      __k_b[0] = false, void()); }
    prot fn _raw_build_stmt(self, init: *Expr, const obj: string) {
        var flags = LowerTargets::raw_flags_var()
        var k     = self._raw_flag_count(init) + 1
        self._cg->out()->spell(
            init->range,
            "{ bool " + flags + "[" + f"{k}" + "]; (",
        )

        self._raw_build(init, obj, flags)
        self._cg->out()->spell(init->range, "void()); }")
    }

    /// The flags one build of `e` may set: one per part, a part built part
    /// by part counting its own parts too (_raw_parts). An upper bound: a
    /// part with nothing to destroy and the last one take none, and a flag
    /// never set folds away.
    prot fn _raw_flag_count(self, e: *Expr) -> u32 {
        var n:   u32 = 0
        var *il?     = dyn_cast<InitListExpr>(e)
        if il != &null {
            for var i: usize = 0; i < il->elements.size(); ++i {
                n += 1 + self._raw_nested_count(il->elements[i])
            }

            return n
        }

        var fields           = create_empty_frozen_list<InitField>()
        var decl_at: [usize]
        var from:    [usize]
        self._raw_order(e, &fields, &decl_at, &from)
        for var k: usize = 0; k < decl_at.size(); ++k {
            n += 1
            if from[k] != usize::MAX {
                n += self._raw_nested_count(fields.get(from[k])->value)
            }
        }

        return n
    }

    priv fn _raw_nested_count(self, v: *Expr?) -> u32 {
        if v == &null || !self._raw_nested(unwrap!(v)) {
            return 0
        }

        return self._raw_flag_count(unwrap!(v))
    }

    /// The part value `v` is built part by part where the part is: an
    /// initializer built in the order written, and an array's literal,
    /// which is never built whole (a placement of one may ask for more
    /// room than the array has).
    priv fn _raw_nested(self, v: *Expr) -> bool {
        return isa<InitListExpr>(v)
            || isa<NamedInitializerExpr>(v) && raw_ordered(v)
            || isa<AnonInitializerExpr>(v) && raw_ordered(v)
    }

    /// The parts of `e` built at `obj` (_raw_parts), each followed by a
    /// comma, then every flag the build set cleared: the value is whole,
    /// so its guards end with the full-expression and destroy nothing.
    prot fn _raw_build(self, e: *Expr, const obj: string, const flags: string) {
        var next: u32 = 0
        self._raw_parts(e, obj, flags, &next, true)
        for var i: u32 = 0; i < next; ++i {
            self._cg->out()->spell(
                e->range,
                flags.copy() + "[" + f"{i}" + "] = false, ",
            )
        }
    }

    /// _raw_build's parts of `e` at `obj`: a record's initializer field by
    /// field (_raw_order), an array's literal element by element, each in
    /// place. A built part is guarded (_raw_guard) unless nothing follows
    /// it in the build (`tail`): its flag is set and a guard made, a
    /// temporary that destroys the part when the full-expression ends with
    /// the flag still set. A later part's value that leaves the function
    /// (a panic it hands on, a jump out of a statement expression) ends
    /// the full-expression there, so exactly the parts built by then are
    /// destroyed, the last built first, as C++ runs the destructors of
    /// temporaries. Returns the flags set for the parts of `e` itself:
    /// clearing them hands `e` to one guard of its own once it is whole.
    priv fn _raw_parts(self,
                       e:           *Expr,
                       const obj:   string,
                       const flags: string,
                       next:        *u32,
                       tail:        bool) -> [u32] {
        var set: [u32]
        var *il?       = dyn_cast<InitListExpr>(e)
        if il != &null {
            var *a? = dyn_cast_if_present<FixedArrayType>(
                canon_unqual(il->type_),
            )

            if a == &null {
                self._ice(
                    il->range,
                    "EmitIR: an array literal built element by element whose type is no array; ListLiteralLowering types every one",
                )
            }

            var *arr  = unwrap!(a)
            var *elem = arr->element
            // A literal shorter than its array leaves the rest to their
            // default, as a braced list does, after the written ones.
            var gap = arr->extent_param == &null
                && (il->elements.size() as u64) < (arr->size_bits as u64)
            for var i: usize = 0; i < il->elements.size(); ++i {
                // a deferred element (ZstLowering) is built here, in place
                var *el = il->elements[i]
                var *u? = dyn_cast<UnaryOperatorExpr>(el)
                self._raw_part(
                    if (u != &null && u->deferred) => (u->operand) else => el,
                    obj.copy() + "[" + f"{i}" + "]",
                    elem,
                    il->range,
                    flags,
                    next,
                    tail && !gap && i + 1 == il->elements.size(),
                    &set,
                )
            }

            if gap {
                self._cg->out()->spell(
                    il->range,
                    "::" + LowerTargets::raw_part_zero_from() + "(" + obj + ", " + f"{il->elements.size()}" + "), ",
                )
            }

            return set
        }

        var fields           = create_empty_frozen_list<InitField>()
        var decl_at: [usize]
        var from:    [usize]
        var *layout?         = self._raw_order(e, &fields, &decl_at, &from)
        var lfields          = decl_fields(layout)
        for var k: usize = 0; k < decl_at.size(); ++k {
            var *fd  = lfields[decl_at[k]]
            var p    = obj.copy() + "." + self._spell.leaf(fd)
            var last = tail && k + 1 == decl_at.size()
            if from[k] == usize::MAX {
                self._raw_default(fd, obj, p, e->range)
                var none: [u32]
                self._raw_guard(
                    e->range,
                    p,
                    fd->type_,
                    flags,
                    next,
                    last,
                    none,
                    &set,
                )
            } else {
                var *f = fields.get(from[k])
                self._raw_part(
                    f->value,
                    p,
                    fd->type_,
                    f->range,
                    flags,
                    next,
                    last,
                    &set,
                )
            }
        }

        return set
    }

    /// The order the parts of `e`, a record's initializer, are built in:
    /// per part, the declaration it is (`decl_at`, into the record's
    /// fields) and the written field that gives its value (`from`, into
    /// `fields`; usize::MAX: its default). Written in declaration order
    /// (one built this way only because a field value is), every field
    /// runs where C++ would run it, a field the initializer leaves out
    /// from its default. Written in another order, the written fields run
    /// as written and the ones left out after them, in declaration order:
    /// a default may read the fields declared before it, all built by
    /// then. Returns the record.
    priv fn _raw_order(self,
                       e:       *Expr,
                       fields:  *FrozenList<InitField>,
                       decl_at: *[usize],
                       from:    *[usize]) -> *Decl? {
        var *ni? = dyn_cast<NamedInitializerExpr>(e)
        var *ai? = dyn_cast<AnonInitializerExpr>(e)
        if ni == &null && ai == &null {
            self._ice(
                e->range,
                "EmitIR: a value built in the order written that is no initializer; SequenceLowering marks only one",
            )
        }

        if ni != &null {
            *fields = ni->fields
        } else {
            *fields = unwrap!(ai)->fields
        }

        var *c? = canon_unqual(e->type_)
        if c == &null || c->kind != TypeKind::RecordType {
            self._ice(
                e->range,
                "EmitIR: an initializer built in the order written of a non-record type",
            )
        }

        var *layout? = Speller::layout_of(
            cast<RecordType>(unwrap!(c))->decl,
            self._cg->instances,
        )

        // A struct's constructors build nothing here: each field is built
        // where it is, as the memberwise constructor would.
        if self._spell.declares_ctor(layout) && !isa_and_present<StructDecl>(layout)
            || decl_bases(layout).size() > 0 {
            self._ice(
                e->range,
                "EmitIR: an initializer built in the order written on a class with a constructor or a base; InitCheck refuses the one, SequenceLowering::_raw_chain marks neither",
            )
        }

        // Each written field's declaration, by name as _init finds it.
        var lfields         = decl_fields(layout)
        var pos:    [usize]
        var ordered         = true
        for var i: usize = 0; i < fields->size(); ++i {
            var nm = self._spell.tok_name(
                fields->get(i)->name,
                self._owning_fid(),
            )

            var at = usize::MAX
            for var fi: usize = 0; fi < lfields.size(); ++fi {
                if !is_null_addr(lfields[fi]) && self._spell.leaf(lfields[fi]) == nm {
                    at = fi
                    break
                }
            }

            if at == usize::MAX {
                self._ice(
                    fields->get(i)->range,
                    "EmitIR: an initializer names a field its record does not declare; ControlTyping checks every one",
                )
            }

            if i > 0 && at < pos[i - 1] {
                ordered = false
            }

            pos.push(at)
        }

        if !ordered {
            for var i: usize = 0; i < fields->size(); ++i {
                decl_at->push(pos[i])
                from->push(i)
            }
        }

        for var fi: usize = 0; fi < lfields.size(); ++fi {
            var *fd = lfields[fi]
            if is_null_addr(fd) || fd->is_static() || fd->is_eval() || fd->is_anonymous_union {
                continue
            }

            var w = usize::MAX
            for var i: usize = 0; i < pos.size(); ++i {
                if pos[i] == fi {
                    w = i
                    break
                }
            }

            if w != usize::MAX && !ordered {
                continue
            }

            decl_at->push(fi)
            from->push(w)
        }

        return layout
    }

    /// The part at `p` built from `v`, in place, then guarded: a value
    /// built part by part (_raw_nested) through _raw_parts, anything else
    /// by the constructor a prvalue of it would run, which builds a value
    /// that can be neither copied nor moved where it is kept. No value:
    /// the part's own default.
    priv fn _raw_part(self,
                      v:           *Expr?,
                      const p:     string,
                      want:        *Type?,
                      at:          SourceRange,
                      const flags: string,
                      next:        *u32,
                      last:        bool,
                      set:         *[u32]) {
        var inner: [u32]
        if v == &null {
            self._cg->out()->spell(
                at,
                "::" + LowerTargets::raw_part_zero() + "(" + p + "), ",
            )
        } else if self._raw_nested(unwrap!(v)) {
            inner = self._raw_parts(unwrap!(v), p, flags, next, last)
        } else {
            self._cg->out()->spell(unwrap!(v)->range, self._raw_new(p) + "(")
            self._value(v, want)
            self._cg->out()->spell(unwrap!(v)->range, "), ")
        }

        self._raw_guard(at, p, want, flags, next, last, inner, set)
    }

    /// `::new (<p's address>, ::__kairo_ulp{}) (<p's type>)`: the head of
    /// a construction at the part `p`, which a parenthesized initializer
    /// follows. The type is read off the place, so a `const` part is built
    /// as one.
    priv fn _raw_new(self, const p: string) -> string {
        return "::new (" + self._raw_addr(
            p,
        ) + ", ::" + LowerTargets::union_local_place() + "{}) (__typeof__(" + p + "))"
    }

    /// The address of the part `p` as a `void*`; the cast pair drops the
    /// `const` of a part that has one, which a placement's operand may
    /// not carry.
    priv fn _raw_addr(self, const p: string) -> string {
        return "const_cast<void*>(static_cast<const volatile void*>(" + LowerTargets::clang_addressof() + "(" + p + ")))"
    }

    /// The field `fd` of the record at `obj`, at `p`, built from its
    /// default: the constant FieldInitLowering folded it to, the thunk
    /// that holds its expression (called on `obj`: it reads the fields
    /// declared before this one, which are built), an array's element
    /// thunks one element each, and with no default the value `{}` gives.
    /// Each construction ends with a comma (_raw_build).
    priv fn _raw_default(self,
                         fd:        *FieldDecl,
                         const obj: string,
                         const p:   string,
                         at:        SourceRange) {
        var folded = self._spell.field_const_default(fd)
        if folded.size() > 0 {
            self._cg->out()->spell(at, self._raw_new(p) + "(" + folded + "), ")
            return
        }

        if fd->init_fold == FieldFold::Thunk {
            var v = self._raw_thunk(obj, fd->init_thunk)
            // the wrapper builds its value itself, in place
            if zst_field_form(fd) == ZstFieldForm::Wrapped {
                v = "::" + LowerTargets::later() + "{" + self._value_closure(
                    self._spell.value_decl(fd->type_, ""),
                ) + v + "; }}"
            }

            self._cg->out()->spell(at, self._raw_new(p) + "(" + v + "), ")
            return
        }

        if fd->init_fold == FieldFold::Elems {
            var next: usize = 0
            var *t? = if (fd->type_ != &null) => (canon_unqual(unwrap!(fd->type_)->canonical))
                              else => &null
            self._raw_default_elems(fd, t, obj, p, &next, at)
            if next != fd->init_elems.size() {
                self._ice(
                    at,
                    "EmitIR: an array field's element thunks do not fill its type",
                )
            }

            return
        }

        self._cg->out()->spell(
            at,
            "::" + LowerTargets::raw_part_zero() + "(" + p + "), ",
        )
    }

    /// The call of `th`, a field-default thunk of the record at `obj`. It
    /// takes a plain `self`; a `const` local's storage is const, which
    /// the object in it is not while it is built.
    priv fn _raw_thunk(self, const obj: string, th: *Decl?) -> string {
        return "::" + LowerTargets::raw_part_mut() + "(" + obj + ")." + self._spell.leaf(
            th,
        ) + "()"
    }

    /// _raw_default for an array field built element by element
    /// (FieldFold::Elems): the leaves of `t` row-major, each from the next
    /// of `fd`'s element thunks.
    priv fn _raw_default_elems(self,
                               fd:        *FieldDecl,
                               t:         *Type?,
                               const obj: string,
                               const p:   string,
                               next:      *usize,
                               at:        SourceRange) {
        var *a? = dyn_cast_if_present<FixedArrayType>(t)
        if a == &null {
            if *next >= fd->init_elems.size() {
                self._ice(
                    at,
                    "EmitIR: an array field has fewer element thunks than its type has elements",
                )
            }

            self._cg->out()->spell(
                at,
                self._raw_new(p) + "(" + self._raw_thunk(
                    obj,
                    fd->init_elems[*next],
                ) + "), ",
            )

            *next += 1
            return
        }

        var *arr = unwrap!(a)
        for var i: u64 = 0; i < (arr->size_bits as u64); ++i {
            self._raw_default_elems(
                fd,
                canon_unqual(arr->element),
                obj,
                p.copy() + "[" + f"{i}" + "]",
                next,
                at,
            )
        }
    }

    /// The guard of the part at `p`, once built (_raw_parts): the flags of
    /// its own parts (`inner`) cleared, then its own flag set and a guard
    /// made, a temporary that destroys it whole. None for the build's last
    /// part, after which nothing can leave (its parts keep their flags
    /// until _raw_build clears them all), nor for a value with nothing to
    /// destroy: a number, a pointer.
    priv fn _raw_guard(self,
                       at:          SourceRange,
                       const p:     string,
                       t:           *Type?,
                       const flags: string,
                       next:        *u32,
                       last:        bool,
                       const inner: [u32],
                       set:         *[u32]) {
        if last {
            return
        }

        var c: *Type? = null
        if t != &null {
            c = canon_unqual(
                if (t->canonical != &null) => (t->canonical) else => t,
            )
        }

        if c != &null && (c->kind == TypeKind::BuiltinType || c->kind == TypeKind::PointerType) {
            return
        }

        for var i: usize = 0; i < inner.size(); ++i {
            self._cg->out()->spell(
                at,
                flags.copy() + "[" + f"{inner[i]}" + "] = false, ",
            )
        }

        var k = *next
        *next += 1
        set->push(k)
        var f = flags.copy() + "[" + f"{k}" + "]"
        self._cg->out()->spell(
            at,
            f.copy() + " = true, (void)::" + LowerTargets::raw_part_guard() + "{" + self._raw_addr(
                p,
            ) + ", &::" + LowerTargets::raw_part_drop() + "<__typeof__(" + p + ")>, &" + f + "}, ",
        )
    }

    /// The borrowed temporary `e`, an initializer built in the order
    /// written whose storage _raw_temps declared ahead of the statement,
    /// as the lvalue the hold yields: built part by part in that storage,
    /// then held to the end of the full-expression, as a temporary of any
    /// other value is, and destroyed there.
    ///
    ///   (<the parts of e at __k_rt0.v, __k_rt0_b>, void(),
    ///    ::__kairo_urh<T>{&__k_rt0.v}).get()
    ///
    /// The `void()` keeps a comma a user's `op,` could match out of it.
    priv fn _raw_temp(self, e: *Expr, row: usize) {
        var store = self._rt_store[row].copy()
        var obj   = store.copy() + "." + LowerTargets::union_local_obj()
        self._cg->out()->spell(e->range, "(")
        self._raw_build(e, obj, store.copy() + "_b")
        self._cg->out()->spell(
            e->range,
            "void(), ::" + LowerTargets::raw_hold() + "<" + self._spell._type(
                e->type_,
            ) + ">{" + LowerTargets::clang_addressof() + "(" + obj + ")}).get()",
        )
    }


    /// An ADT variant built in place: the enum's tagged constructor,
    /// `T(::__kairo_adt_variant<I>{})` for a variant without a payload, the field
    /// constructor `T{::__kairo_adt_variant<I>{}, f0, f1}` where the variant's
    /// AdtCtorForm gives one, and otherwise
    ///
    ///   T(::__kairo_adt_variant<I>{}, [&]() noexcept -> P { return { f0, f1 }; })
    ///
    /// with P the variant's payload struct named through T. The union member
    /// is initialized from the lambda's prvalue, so the payload is built in
    /// place: no copy or move is asked of it. The fields are in declaration
    /// order, which a braced list runs left to right; where the written order
    /// differs and matters, SequenceLowering has bound them to locals.
    prot fn _variant_init(self, n: *VariantInitExpr) {
        if n->type_ == &null {
            self._ice(
                n->range,
                "EmitIR: untyped variant construction reached codegen; ControlTyping types it",
            )
        }

        var *en? = dyn_cast_if_present<EnumDecl>(n->en)
        if en == &null {
            self._ice(n->range, "EmitIR: variant construction with no enum")
        }

        if !unwrap!(en)->is_adt {
            self._ice(
                n->range,
                "EmitIR: VariantInitExpr of a plain enum; VariantInitLowering spells a plain variant as its enumerator",
            )
        }

        var *v = unwrap!(en)->variants[n->variant as usize]
        var t  = self._spell._type(n->type_)
        var tag = "::" + LowerTargets::adt_variant_tag() + "<" + f"{n->variant}" + ">{}"
        if v->payload.size() == 0 {
            self._cg->out()->spell(n->range, t + "(" + tag + ")")
            return
        }

        // The field constructor, braced: a braced list runs its clauses left
        // to right even when it calls a constructor, so the payload's order
        // is the lambda form's (SequenceLowering's contract).
        if v->adt_ctor == AdtCtorForm::Fields || v->adt_ctor == AdtCtorForm::Both && n->field_ctor {
            self._cg->out()->spell(n->range, t + "{" + tag)
            for var i: usize = 0; i < n->fields.size(); ++i {
                self._cg->out()->spell(n->range, ",")
                // One field of a builtin type that names no parameter: the
                // generic ADT's lambda form `(tag, F&&)` is the better match
                // for an argument C++ sees at another type (the literal `7`
                // for a `u8`), and then calls it. EnumLayoutLowering writes
                // that conversion where the field's type is a parameter's;
                // here the field's own type is spelled.
                var *ft? = v->payload[i]->type_
                if n->fields.size() == 1
                    && ft != &null
                    && ft->canonical != &null
                    && !ft->is_dependent()
                    && !Speller::is_unit(ft)
                    && isa_and_present<BuiltinType>(canon_unqual(ft->canonical)) {
                    self._cast_to(ft, n->fields[i], "static_cast")
                } else {
                    self._value(n->fields[i], ft)
                }
            }

            self._cg->out()->spell(n->range, "}")
            return
        }

        var leaf = LowerTargets::adt_payload_type(self._spell.leaf(v))

        var pt = self._spell.dependent_member_type(n->type_, leaf)
        // A pack-expanded variant's element K: the constructor takes the
        // variant's tag, then K's, and the payload is the member template at
        // the element (InterfaceEmitter writes both). Always at a concrete
        // instance (ControlTyping refuses a dependent one).
        if n->pack_index >= 0 {
            if n->pack_elem == &null {
                self._ice(
                    n->range,
                    "EmitIR: a pack-expanded variant built with no element type; VariantInitLowering records it",
                )
            }

            var el = self._spell._type(n->pack_elem)
            if unwrap!(n->type_)->is_dependent() || unwrap!(n->type_)->is_instantiation_dependent() {
                // An error built at a dependent panic result (a generic body,
                // Compiler/Spec/Panic.md#generic-bodies): its place in the set is the one C++ ordered
                // at the instance, `__kairo_pidx<E>`, never Sema's.
                tag += ", ::" + LowerTargets::adt_variant_tag() + "<::" + LowerTargets::panic_elem_index() + "<" + el + ">(static_cast<" + t + "*>(nullptr))>{}"
                pt = Speller::_member_type(t, true, leaf, "<" + el + ">")
            } else {
                tag += ", ::" + LowerTargets::adt_variant_tag() + "<" + f"{n->pack_index}" + ">{}"
                pt = Speller::_member_type(t, false, leaf, "<" + el + ">")
            }

            // A site slot's pack constructor takes the site id (Compiler/Spec/Panic.md
            // §1.4; InterfaceEmitter writes it): 0 for none.
            if unwrap!(en)->adt_site_field != &null {
                tag += ", " + f"{n->site}" + "u"
            }
        }

        // always_inline, as the constructor is (InterfaceEmitter::
        // _lambda_ctor): inlined late, the closure keeps the result in memory.
        self._cg->out()->spell(
            n->range,
            self._spell.payload_lambda_head(t, tag, pt, self._ns_init, true),
        )

        // the lambda body is a block scope
        var saved_ns = self._ns_init
        self._ns_init = false
        for var i: usize = 0; i < n->fields.size(); ++i {
            if i > 0 {
                self._cg->out()->spell(n->range, ",")
            }

            var *fd = v->payload[i]
            var *f  = n->fields[i]
            // An array member takes bare braces, as in _init.
            var fc: *Type? = null
            if fd->type_ != &null && unwrap!(fd->type_)->canonical != &null {
                fc = canon_unqual(unwrap!(fd->type_)->canonical)
            }

            var *il? = dyn_cast<InitListExpr>(f)
            var *pg? = dyn_cast_if_present<GenericParamType>(fc)
            if il != &null && fc != &null && fc->kind == TypeKind::FixedArrayType {
                self._init_list(il, true)
            } else if n->pack_index >= 0 && pg != &null && pg->is_pack {
                self._value(f, n->pack_elem) // the pack field holds the element.
            } else {
                self._field_value(f, fd->type_, fd)
            }
        }

        self._ns_init = saved_ns
        self._cg->out()->spell(n->range, "}; })")
    }

    /// The head of a closure written at a value position, returning `ty`
    /// (LowerTargets::value_closure). `[&]` reaches the locals the value
    /// reads; a global's initializer has none, and no capture-default is
    /// allowed there.
    priv fn _value_closure(self, const ty: string) -> string {
        return LowerTargets::value_closure(
            if (self._ns_init) => ("[]") else => "[&]",
            self._cg->opts.unwind,
            ty,
        )
    }

    /// A deferred field value (UnaryOperatorExpr::deferred): the closure its
    /// constructor calls where it builds the field.
    ///
    ///   ::__kairo_later{[&]() noexcept -> T { return v; }}
    prot fn _deferred(self, n: *UnaryOperatorExpr) {
        self._deferred_value(n->operand, n->type_)
    }

    /// The value `v` of type `t` in that closure.
    priv fn _deferred_value(self, v: *Expr, t: *Type?) {
        self._cg->out()->spell(
            v->range,
            "::" + LowerTargets::later() + "{" + self._value_closure(
                self._spell.value_decl(t, ""),
            ),
        )

        // the closure's body is a block scope, as a payload's is
        var saved_ns = self._ns_init
        self._ns_init = false
        self._value(v, t)
        self._ns_init = saved_ns
        self._cg->out()->spell(v->range, "; }}")
    }

    /// An array where a `[T; N]?` is wanted: `Null<__kairo_arr<T, N>>(a)`,
    /// direct-initialized. The nullable holds the array's record
    /// (Speller::type_specifier); the array converts to it through the
    /// record's constructor, and copy-initialization would need that
    /// conversion and the nullable's own in one step, which C++ never takes.
    /// An array has no source but a list literal (collections.mdx), so this
    /// is every `T -> T?` of an array. True when it emitted.
    prot fn _nullable_array_value(self,
                                  e:     *Expr?,
                                  want:  *Type?,
                                  subst: *InstanceEntry? = null) -> bool {
        if e == &null || e->type_ == &null || want == &null || want->canonical == &null {
            return false
        }

        if !isa_and_present<FixedArrayType>(Speller::strip_ref(e->type_)) {
            return false
        }

        if !isa_and_present<NullableType>(canon_unqual(want->canonical)) {
            return false
        }

        self._cg->out()->spell(unwrap!(e)->range, self._spell._type(want, subst) + "(")
        self._value(e, unwrap!(e)->type_, subst)
        self._cg->out()->spell(unwrap!(e)->range, ")")
        return true
    }

    /// `T{typename T::__kairo_mw{}, v0, v1, ...}`: braces on a struct that
    /// declares a constructor, through its memberwise constructor
    /// (InterfaceEmitter::_memberwise_ctor). One value per slot in storage
    /// order, as a designated initializer has them, so they run in the same
    /// order: a written field's value, an array's leaves from its literal
    /// (a leaf the literal leaves out the zero tag), and the tag for a field
    /// the braces leave out, which takes its default there.
    priv fn _memberwise(self, e: *Expr, fields: FrozenList<InitField>, layout: *Decl) {
        var ty = self._spell._type(e->type_)
        var mw = "typename " + ty.copy() + "::" + LowerTargets::memberwise_tag() + "{}"
        self._cg->out()->spell(e->range, ty.copy() + "{" + mw.copy())
        var lfields = decl_stored_fields(layout)
        for var fi: usize = 0; fi < lfields.size(); ++fi {
            var *fd = lfields[fi]
            var n   = Speller::memberwise_slots(fd)
            if n == 0 {
                continue
            }

            if Speller::param_array_field(fd) {
                self._ice(
                    e->range,
                    "EmitIR: braces on a struct with a constructor or a field left unset, and an array field sized by a value parameter; InitCheck refuses them",
                )
            }

            var *f? = self._named_field(fields, self._spell.leaf(fd))
            if f == &null {
                var part = self._spell.unset_part(e->type_, fd)
                if part.size() > 0 {
                    self._cg->out()->spell(e->range, ", " + part)
                    continue
                }

                for var j: u64 = 0; j < n; ++j {
                    self._cg->out()->spell(e->range, ", " + mw.copy())
                }

                continue
            }

            var *fc? = if (fd->type_ != &null && unwrap!(fd->type_)->canonical != &null) => (canon_unqual(
                           unwrap!(fd->type_)->canonical,
                       ))
                       else => &null
            if isa_and_present<FixedArrayType>(fc) {
                self._memberwise_leaves(f->value, unwrap!(fc), ty, f->range)
                continue
            }

            self._cg->out()->spell(f->range, ",")
            self._field_value(f->value, fd->type_, fd)
        }

        self._cg->out()->spell(e->range, "}")
    }

    /// The entry of `fields`, an initializer's, for the field spelled
    /// `fname`; null when it leaves that field out.
    priv fn _named_field(self, fields: FrozenList<InitField>, const fname: string) -> *InitField? {
        for var i: usize = 0; i < fields.size(); ++i {
            if self._spell.tok_name(fields.get(i)->name, self._owning_fid()) == fname {
                return fields.get(i)
            }
        }

        return &null
    }

    /// The leaves of array type `t` from `v`, its list literal, row-major,
    /// each after a comma (_memberwise); the zero tag for each leaf past
    /// the literal's end. `[x; N]` is `x` in each of its N leaves.
    priv fn _memberwise_leaves(self, v: *Expr?, t: *Type, const ty: string, at: SourceRange) {
        var *a   = cast<FixedArrayType>(t)
        var *el? = canon_unqual(a->element)
        var *il? = dyn_cast_if_present<InitListExpr>(v)
        if v != &null && il == &null {
            self._ice(
                at,
                "EmitIR: an array field built from braces whose value is no list literal; ControlTyping requires one (SC083E)",
            )
        }

        for var i: u64 = 0; i < (a->size_bits as u64); ++i {
            var x: *Expr? = null
            if il != &null && (i as usize) < il->length() {
                x = il->elements[if (il->repeat) => (0 as usize) else => i as usize]
            }

            if isa_and_present<FixedArrayType>(el) {
                self._memberwise_leaves(x, unwrap!(el), ty, at)
                continue
            }

            if x == &null {
                self._cg->out()->spell(
                    at,
                    ", typename " + ty + "::" + LowerTargets::memberwise_zero() + "{}",
                )

                continue
            }

            self._cg->out()->spell(at, ",")
            self._value(x, a->element)
        }
    }
}
