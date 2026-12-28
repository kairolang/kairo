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
import AST::AttrFacts::AttrFacts
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::DeclFacts::{
    decl_bases,
    decl_fields,
    decl_pattern,
    decl_stored_fields,
}
import AST::ExprFacts::{
    field_choice,
    given_value,
    if_of_lvalues,
    stmt_expr_value,
    value_arms_of,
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
    float_precision,
    float_widens_exactly,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    EnumDecl,
    FieldDecl,
    FieldFold,
    StructDecl,
}
import AST::Node::Expressions::{
    AnonInitializerExpr,
    BinaryOperatorExpr,
    IfExpr,
    InitField,
    InitListExpr,
    ListLiteralExpr,
    NamedInitializerExpr,
    ParenExpr,
    StmtExpr,
    UnaryOperatorExpr,
    VariantInitExpr,
    in_braces,
    raw_ordered,
    serves_unset,
    values_apart,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    FloatingLiteralExpr,
    IntegerLiteralExpr,
    StringLiteralExpr,
}
import AST::Node::Statements::ExpressionStmt
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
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
import Codegen::Emit::EmitIR::{
    EmitIR,
    RepeatedElement,
}
import Codegen::Emit::Exprs
import Codegen::Emit::Forms
import Codegen::Emit::Lanes
import Codegen::Spell::Spell::Speller
import Lexer::Immediate::Immediate
import Location::SourceRange::SourceRange
import Native::Shims::{
    bf16_literal_bits,
    f32_literal_exact,
    f8_literal_bits,
}
import Sema::Check::FieldNumber::FieldNumber
import Sema::Foreign::MacroConst::CTypes::{
    CIntType,
    CRank,
}
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Type::Conversion::{
    LiteralRound,
    literal_fits_float,
    round_literal_at,
}
import Sema::Type::OverloadResolution::{
    ArgInfo,
    LitKind,
    literal_result_of,
    literal_shape_of,
    number_leaves,
    number_operator,
}
import Support::Escape::c_string_literal
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// The bit of EmitIR::_field_kinds past those of the number types: a class holds
/// one of them. A table of such is no constant, and `[x; N]` makes N objects.
eval CLASS_KIND: u64 = 1 << 63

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
            // `0xF000_0000` keeps its base: it is an `unsigned`, a decimal
            // of that size a `long`, and an overload set tells them apart.
            var cxx_v = if (!suffixed
                            && d->base != 10
                            && d->value_lo >> 31 == 1) => (f"{d->value_lo:#x}")
                        else => self._int_text(&null, 0, d->value_lo, false)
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
    /// more, or a `0xF0000000`, an `unsigned` to C++: the negated value
    /// itself, exactly typed, instead of a negation C++ does in its own type.
    /// `-128i8` negated after the cast is the int 128, and initializing an i8
    /// with it is a constant-conversion warning; the i64 and i128 minimums
    /// overflow outright; `-0xF0000000` wraps to 268435456. Null when `n` is
    /// not that.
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
            || lit->get_value_lo() >> 63 != 0
            || (lit->imm->base != 10 && lit->get_value_lo() >> 31 == 1) {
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
    /// bodies only ever go through clang. `own` is the type the numbers of an
    /// array field of a dependent record have at the instance (_own_number), and
    /// `typed` what X typed for `n`.
    prot fn _init_list(self,
                       n:         *InitListExpr,
                       bare:      bool,
                       const own: string = "",
                       typed:     *Expr? = null) {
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

        // `[x; N]` spells `x` N times: each element is built from it anew. A plain
        // number is spelled once for all, which C++ knows as an extension only:
        // a C++ unit's own flags may refuse it.
        var once = own.size() > 0
            && !self._cg->for_cxx
            && n->repeat
            && n->repeat_n > 1
            && self._plain_leaves(n, typed)
        if once {
            self._cg->out()->spell(n->range, f"[0 ... {n->repeat_n - 1}] = ")
        }

        for var i: usize = 0; i < (if (once) => (1) else => n->length()); ++i {
            if i > 0 {
                self._cg->out()->spell(n->range, ",")
            }

            var from = if (n->repeat) => (0 as usize) else => i
            var *el  = n->elements[from]
            var *w?  = self._typed_element(typed, n, from)
            if isa<InitListExpr>(el) {
                if late {
                    self._deferred_value(el, elem)
                } else {
                    self._init_list(cast<InitListExpr>(el), !zst, own, w)
                }

                continue
            }

            var call = self._repeat_call(el)
            if call.size() > 0 {
                self._cg->out()->spell(el->range, call)
            } else {
                self._element(el, w, elem, own)
            }
        }

        self._cg->out()->spell(n->range, "}")
    }

    /// The element `el`, not a list, of an array literal in place: a number of
    /// type `own` in braces on a dependent record (_own_number).
    priv fn _element(self, el: *Expr, typed: *Expr?, want: *Type?, const own: string) {
        if own.size() == 0
            || field_choice(el) != &null
            || !isa_and_present<BuiltinType>(canon_unqual(el->type_)) {
            self._value(el, want)
            return
        }

        var small = self._small_whole(if (typed != &null) => (typed) else => el)
        if small.size() > 0 {
            self._cg->out()->spell(
                el->range,
                "static_cast<" + own + ">(" + small + ")",
            )
        } else {
            self._own_number(el->range, el, typed, want, &null, own)
        }
    }

    /// Every leaf of the array literal `n` is a number that is spelled plainly
    /// (_plain_number), and no class is made from it. `typed` is what X typed for `n`.
    priv fn _plain_leaves(self, n: *InitListExpr, typed: *Expr?) -> bool {
        if (self._field_kinds & CLASS_KIND) != 0 {
            return false
        }

        for var i: usize = 0; i < n->elements.size(); ++i {
            var *el  = n->elements[i]
            var *w?  = self._typed_element(typed, n, i)
            var *il? = dyn_cast<InitListExpr>(el)
            var ok = if (il != &null) => (self._plain_leaves(unwrap!(il), w))
                     else => self._plain_number(el, w, "").size() > 0
            if !ok {
                return false
            }
        }

        return n->length() > 0
    }

    /// The text of the constant `e` that a cast to `own` makes the right number in
    /// each type the field being written has (_field_kinds); "" for anything else, a
    /// number that one of them does not hold too: _own_number's closure refuses it
    /// there. A table has thousands, and each closure is a class of its own to clang.
    priv fn _plain_number(self, e: *Expr, typed: *Expr?, const own: string) -> string {
        var *x? = given_value(if (typed != &null) => (typed) else => e, true)
        if self._field_kinds == 0
            || !isa_and_present<BuiltinType>(canon_unqual(e->type_))
            || field_choice(e) != &null {
            return ""
        }

        var kinds: [BuiltinKind]
        for var k: u32 = 0; k < ((BuiltinKind::COUNT as u8) as u32); ++k {
            if ((self._field_kinds >> k) & 1) != 0 {
                kinds.push((k as u8) as BuiltinKind)
            }
        }

        return FieldNumber::in_each(self._cg->ctx, x, kinds, own)
    }

    /// The number `e`, whose type is its own, goes into each type the field being
    /// written has as it is: a cast to the field's type is the conversion.
    priv fn _fits_as_is(self, e: *Expr, typed: *Expr?) -> bool {
        var *b?  = dyn_cast_if_present<BuiltinType>(canon_unqual(e->type_))
        var *u?  = dyn_cast<UnaryOperatorExpr>(e)
        var seen = 0 as usize
        if self._field_kinds == 0
            || b == &null
            || typed == &null
            || u != &null && u->deferred
            || self._number_marks(typed, &seen).size() > 0
            || seen > 0 {
            return false
        }

        var *from = builtin_info(self._spell.size_fold(b->builtin))
        for var k: u32 = 0; k < ((BuiltinKind::COUNT as u8) as u32); ++k {
            if ((self._field_kinds >> k) & 1) == 0 {
                continue
            }

            var *to = builtin_info((k as u8) as BuiltinKind)
            var ok = if (from->is_float()) => (from == to
                         || float_widens_exactly(&from->fp, &to->fp))
                     else => from->is_integer()
                         && from->bits > 0
                         && (if (to->is_float()) => (from->bits <= float_precision(
                                 &to->fp,
                             ))
                             else => from->is_signed() == to->is_signed() && from->bits <= to->bits
                                 || to->is_signed() && from->bits < to->bits)
            if !ok {
                return false
            }
        }

        return true
    }

    /// The number types that field `name`, or the elements of it, an array, have in
    /// the declarations that serve an instance of record type `t`, a bit each, and
    /// CLASS_KIND where a class holds one: an f8, a `T?`. 0 where one is no number,
    /// an f256 or f512, or known per instance only.
    priv fn _kinds_of(self, t: *Type?, const name: string) -> u64 {
        var ds         = Speller::serving(t, self._cg->instances)
        var kinds: u64 = 0
        for var i: usize = 0; i < ds.size(); ++i {
            var one: u64 = 0
            var fs       = decl_stored_fields(ds[i])
            for var j: usize = 0; j < fs.size(); ++j {
                if is_null_addr(fs[j]) || self._spell.leaf(fs[j]) != name || fs[j]->type_ == &null {
                    continue
                }

                var *leaf? = EmitIR::_leaf_type(unwrap!(fs[j]->type_)->canonical)
                var k      = Speller::held_number(self._cg->ctx, leaf)
                if k != BuiltinKind::COUNT {
                    var number = Speller::number_slot(leaf, leaf)
                    one = (1 as u64) << ((k as u8) as u32) | (if (number) => (0) else => CLASS_KIND)
                }
            }

            if one == 0 {
                return 0
            }

            kinds |= one
        }

        return kinds
    }

    /// The type of the elements of array type `t`, however deep, or `t` itself.
    priv static fn _leaf_type(t: *Type?) -> *Type? {
        var *c? = canon_unqual(t)
        while isa_and_present<FixedArrayType>(c) {
            c = canon_unqual(cast<FixedArrayType>(unwrap!(c))->element)
        }

        return c
    }

    /// The call of the function element `el` is written as (_with_repeats), "" for
    /// one that stands where it is wanted.
    priv fn _repeat_call(self, el: *Expr) -> string {
        for var i: usize = self._rep_elems.size(); i > 0; --i {
            if self._rep_elems[i - 1] == el {
                return LowerTargets::repeat_fn(self._rep_names[i - 1]) + "()"
            }
        }

        return ""
    }

    /// _repeated for each of `fields` of the braces `e` of type `ty`: what
    /// _with_repeats writes once. `ask` as in _init.
    priv fn _repeats(self,
                     e:        *Expr,
                     fields:   FrozenList<InitField>,
                     lfields:  FrozenList<*FieldDecl>,
                     const ty: string,
                     ask:      bool,
                     out:      *[RepeatedElement]) {
        var held = self._field_kinds
        for var i: usize = 0; i < lfields.size(); ++i {
            var *fd = lfields[i]
            var *f? = if (!is_null_addr(fd)) => (self._named_field(
                          fields,
                          self._spell.leaf(fd),
                      ))
                      else => &null
            if f == &null || fd->type_ == &null {
                continue
            }

            self._field_kinds = self._kinds_of(e->type_, self._spell.leaf(fd))
            if ask && self._tabled(f->value, f->typed, unwrap!(fd->type_)->canonical) {
                continue
            }

            self._repeated(
                f->value,
                f->typed,
                unwrap!(fd->type_)->canonical,
                false,
                if (ask) => ("") else => self._elements_type(fd, ty),
                ask && self._read_first(fields, lfields, fd),
                out,
            )
        }

        self._field_kinds = held
    }

    /// The type field `fd`, or each element of it, an array, has in record type
    /// `ty`, as C++ reads it off the class that serves.
    priv fn _elements_type(self, fd: *FieldDecl, const ty: string) -> string {
        return "__remove_cv(__remove_all_extents(decltype(" + Speller::_member_type(
            ty,
            false,
            self._spell.leaf(fd),
            "",
        ) + ")))"
    }

    /// Array literal `v`, the value of a field of type `t`, is a number spelled
    /// plainly in each of its places: _asked hands the class one table for it.
    priv fn _tabled(self, v: *Expr?, typed: *Expr?, t: *Type?) -> bool {
        var *il? = dyn_cast_if_present<InitListExpr>(v)
        return il != &null && EmitIR::_filled(il, t) && self._plain_leaves(unwrap!(il), typed)
    }

    /// `v` gives each leaf of array type `t` a value.
    priv static fn _filled(v: *Expr?, t: *Type?) -> bool {
        var *a?  = dyn_cast_if_present<FixedArrayType>(canon_unqual(t))
        var *il? = dyn_cast_if_present<InitListExpr>(v)
        if a == &null || il == &null {
            return a == &null && il == &null
        }

        var ok = il->length() as u64 == a->size_bits as u64
            && zst_verdict(a->element) != ZstVerdict::Yes
        for var i: usize = 0; ok && i < il->elements.size(); ++i {
            ok = EmitIR::_filled(il->elements[i], a->element)
        }

        return ok
    }

    /// The call of the function (_repeat_call) that gives every leaf of `v`, the
    /// value of an array field of type `t`; "" where they are not all one element.
    priv fn _repeat_all(self, v: *Expr?, t: *Type?) -> string {
        var *x? = v
        while isa_and_present<InitListExpr>(x) && cast<InitListExpr>(unwrap!(x))->elements.size() == 1 {
            x = cast<InitListExpr>(unwrap!(x))->elements[0]
        }

        return if (x == &null || x == v || !EmitIR::_filled(v, t)) => ("")
               else => self._repeat_call(unwrap!(x))
    }

    /// `f` gives array field `fd` of the braces `e` one value for all of its slots.
    priv fn _one_value(self, e: *Expr, f: *InitField, fd: *FieldDecl) -> bool {
        var *t?  = if (fd->type_ != &null) => (unwrap!(fd->type_)->canonical) else => &null
        var held = self._field_kinds
        self._field_kinds = self._kinds_of(e->type_, self._spell.leaf(fd))
        var ok = self._repeat_all(f->value, t).size() > 0 || self._tabled(f->value, f->typed, t)
        self._field_kinds = held
        return ok
    }

    /// The one value _asked gives for all the slots of field `fd`, an array: a table
    /// of plain numbers (LowerTargets::memberwise_table), or as many calls of one
    /// function (LowerTargets::memberwise_each). For _one_value alone.
    priv fn _whole_field(self, e: *Expr, f: *InitField, fd: *FieldDecl) {
        var *t?  = if (fd->type_ != &null) => (unwrap!(fd->type_)->canonical) else => &null
        var *s   = self._cg->out()
        var n    = Speller::memberwise_slots(fd)
        var call = self._repeat_all(f->value, t)
        if call.size() > 0 {
            s->spell(
                f->range,
                ", ::" + LowerTargets::memberwise_each() + "<decltype(" + call + f"), {n}>" + "{{",
            )

            for var i: u64 = 0; i < n; ++i {
                s->spell(f->range, (if (i == 0) => ("") else => ", ") + call)
            }

            s->spell(f->range, "}}")
            return
        }

        var held = self._field_kinds
        self._field_kinds = self._kinds_of(e->type_, self._spell.leaf(fd))
        if self._tabled(f->value, f->typed, t) {
            s->spell(
                f->range,
                ", ::" + LowerTargets::memberwise_table() + "{[]([[maybe_unused]] auto* __kp, [[maybe_unused]] " + LowerTargets::cxx_size_t() + " __ki) { using __kt = __remove_pointer(decltype(__kp)); static constexpr __kt __kv[] = {",
            )

            var *il = cast<InitListExpr>(unwrap!(f->value))
            var one = EmitIR::_one_leaf(il)
            self._table_leaves(il, f->typed, one)
            s->spell(
                f->range,
                "}; return __kv[" + (if (one) => ("0") else => "__ki") + "]; }}",
            )

            self._field_kinds = held
            return
        }

        self._field_kinds = held
        self._ice(
            f->range,
            "EmitIR: an array field given as one value is no table and no repeat; _one_value decides it",
        )
    }

    /// The array literal `il` has one leaf, in each of its places.
    priv static fn _one_leaf(il: *InitListExpr) -> bool {
        var x: *Expr = il
        while isa<InitListExpr>(x) && cast<InitListExpr>(x)->elements.size() == 1 {
            x = cast<InitListExpr>(x)->elements[0]
        }

        return !isa<InitListExpr>(x)
    }

    /// The leaves of `il` (_tabled) in a table's braces, row-major; with `one`
    /// only the first.
    priv fn _table_leaves(self, il: *InitListExpr, typed: *Expr?, one: bool) {
        for var i: usize = 0; i < (if (one) => (1) else => il->length()); ++i {
            var from  = if (il->repeat) => (0 as usize) else => i
            var *x    = il->elements[from]
            var *w?   = self._typed_element(typed, il, from)
            var *sub? = dyn_cast<InitListExpr>(x)
            if i > 0 {
                self._cg->out()->spell(x->range, ", ")
            }

            if sub != &null {
                self._table_leaves(unwrap!(sub), w, one)
            } else {
                self._cg->out()->spell(
                    x->range,
                    "static_cast<__kt>(" + self._plain_number(x, w, "__kt") + ")",
                )
            }
        }
    }

    /// Adds the elements of `v`, the value of a field of type `t` or a part of
    /// one, that are under a `[x; N]` and that nothing else writes once. The rest
    /// as RepeatedElement's.
    priv fn _repeated(self,
                      v:         *Expr?,
                      typed:     *Expr?,
                      t:         *Type?,
                      inside:    bool,
                      const own: string,
                      copy:      bool,
                      out:       *[RepeatedElement]) {
        var *a?  = dyn_cast_if_present<FixedArrayType>(canon_unqual(t))
        var *il? = dyn_cast_if_present<InitListExpr>(v)
        if il == &null {
            // a place the class reads itself is no evaluation, and has no copy
            var *p?  = self._strip(v)
            var read = own.size() == 0 && !copy && p != &null && p->is_lvalue()
            if inside && v != &null && !read {
                out->push(
                    RepeatedElement {
                        el: unwrap!(v),
                        typed: typed,
                        want: t,
                        own: own.copy(),
                        copy: copy
                    },
                )
            }

            return
        }

        // a zero-sized element is built by its array's class, at its address
        if a == &null
            || zst_verdict(a->element) == ZstVerdict::Yes
            || own.size() > 0 && self._plain_leaves(unwrap!(il), typed) {
            return
        }

        for var i: usize = 0; i < il->elements.size() && i < il->length(); ++i {
            self._repeated(
                il->elements[i],
                self._typed_element(typed, unwrap!(il), i),
                a->element,
                inside || il->repeat && il->repeat_n > 1,
                own,
                copy,
                out,
            )
        }
    }

    /// `body`, the braces `e` of type `ty`, with each of `reps` a function that its
    /// N elements call: as many evaluations as elements, each where its element
    /// stands, and one text.
    ///
    ///   [&](auto&& __kairo_rep0) -> T { return T{.k = {__kairo_rep0(), __kairo_rep0()}}; }([&]() -> E { return x; })
    ///
    /// The braces are in a closure too, for its parameter to name the function:
    /// Expressions::values_apart says that no value of theirs minds.
    priv fn _with_repeats(self,
                          e:          *Expr,
                          const reps: [RepeatedElement],
                          const ty:   string,
                          body:       fn()) {
        var *s    = self._cg->out()
        var first = self._rep_elems.size()
        var ps    = ""
        for var i: usize = 0; i < reps.size(); ++i {
            ps += (if (i == 0) => ("")
                   else => ", ") + "[[maybe_unused]] auto&& " + LowerTargets::repeat_fn(
                self._rep_next,
            )

            self._rep_elems.push(reps[i].el)
            self._rep_names.push(self._rep_next)
            self._rep_next += 1
        }

        s->spell(
            e->range,
            LowerTargets::closure_head(
                if (self._ns_init) => ("[]") else => "[&]",
                ps,
                self._cg->opts.unwind,
                ty,
            ) + "return ",
        )

        var saved_ns = self._ns_init
        self._ns_init = false
        body()
        self._ns_init = saved_ns
        while self._rep_elems.size() > first {
            self._rep_elems.pop()
            self._rep_names.pop()
        }

        s->spell(e->range, "; }(")
        for var i: usize = 0; i < reps.size(); ++i {
            var *el   = reps[i].el
            var asked = reps[i].own.size() == 0
            s->spell(
                el->range,
                (if (i == 0) => ("") else => ", ") + self._value_closure(
                    if (asked) => ("auto") else => reps[i].own.copy(),
                ),
            )

            self._ns_init = false
            if asked {
                self._slot_value(
                    el,
                    reps[i].typed,
                    reps[i].want,
                    &null,
                    true,
                    reps[i].copy,
                )
            } else {
                self._element(el, reps[i].typed, reps[i].want, reps[i].own)
            }

            self._ns_init = saved_ns
            s->spell(el->range, "; }")
        }

        s->spell(e->range, ")")
    }

    /// The digits of `e`, a literal that is a whole number from 0 to 127, or for
    /// one with a point from 0 to 9; "" for anything else. No number type is out of
    /// range for it, and in one too narrow to hold it (17 in `f8e4m3`) the cast
    /// rounds it once, as the literal is, so an element is spelled without
    /// _own_number's closure: a table of zeros has thousands. What cannot take it,
    /// a `bool` or an integer for `0.0`, Sema refuses at the use (SC028E).
    priv fn _small_whole(self, e: *Expr?) -> string {
        var *x? = given_value(e, true)
        var a   = ArgInfo()
        if x == &null
            || isa<UnaryOperatorExpr>(x)
            || !literal_shape_of(self._cg->ctx, unwrap!(x), &a) {
            return ""
        }

        if a.lit == LitKind::Int {
            return if (!a.lit_big && a.lit_hi == 0 && a.lit_lo <= 127) => f"{a.lit_lo}" else => ""
        }

        var n = a.lit_text.size()
        if a.lit != LitKind::Float || n < 3 {
            return ""
        }

        var s = a.lit_text.data()
        for var i: usize = 2; i < n; ++i {
            if s[i] != ('0' as u8) {
                return ""
            }
        }

        var d = s[0] as i32 - ('0' as i32)
        return if (s[1] == ('.' as u8) && d >= 0 && d <= 9) => f"{d}" else => ""
    }

    /// What X typed for element `i` of the array literal `il`, for which it
    /// typed `typed`; null when that has no elements of its own.
    priv fn _typed_element(self, typed: *Expr?, il: *InitListExpr, i: usize) -> *Expr? {
        var *ll? = dyn_cast_if_present<ListLiteralExpr>(self._strip(typed))
        return if (ll != &null && ll->elements.size() == il->elements.size()) => (ll->elements[i])
               else => &null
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
                    "EmitIR: an initializer built in the order written reached a prvalue position; only a local's declaration, held storage and a borrowed temporary build one (_union_local_decl, _remake, _raw_temps)",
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

        var *layout? = Speller::checked_layout(
            cast<RecordType>(unwrap!(c)),
            self._cg->instances,
        )

        // Where the class differs per instance the values are handed to a
        // closure that asks it, unless one of them has to be built in braces.
        var ask = Speller::braces_ask(e->type_, self._cg->instances) && !in_braces(e)
        var called = Speller::braces_call(layout)
        if !called && self._spell.declares_ctor(layout) {
            self._ice(
                e->range,
                "EmitIR: initializer on a class with a constructor; InitCheck refuses it (SC088E)",
            )
        }

        // The order the class declares its members in, which is the order
        // the record stores them: C++ designated initializers may not
        // reorder.
        var lfields = decl_stored_fields(layout)
        for var i: usize = 0; i < fields.size(); ++i {
            var fname = self._spell.tok_name(
                fields.get(i)->name,
                self._owning_fid(),
            )

            var found = false
            for var fi: usize = 0; !found && fi < lfields.size(); ++fi {
                found = !is_null_addr(lfields[fi]) && self._spell.leaf(lfields[fi]) == fname
            }

            // both forms below walk the record's fields, so this value would
            // be dropped without a word
            if !found {
                self._ice(
                    fields.get(i)->range,
                    "EmitIR: an initializer names a field its record does not declare; ControlTyping checks every one",
                )
            }
        }

        var ty = self._spell._type(e->type_)
        var several = Speller::serving(e->type_, self._cg->instances).size() > 1
        var reps: [RepeatedElement]
        if several && values_apart(e) {
            self._repeats(e, fields, lfields, ty, ask, &reps)
        }

        if reps.size() > 0 {
            self._with_repeats(
                e,
                reps,
                ty.copy(),
                fn () {
                    if ask {
                        self._asked(e, fields, unwrap!(layout), ty)
                    } else {
                        self._aggregate(e, fields, lfields, ty, true)
                    }
                },
            )

            return
        }

        if ask {
            self._asked(e, fields, unwrap!(layout), ty)
            return
        }

        if called {
            self._memberwise(e, fields, unwrap!(layout), ty)
            return
        }

        self._aggregate(e, fields, lfields, ty, several)
    }

    /// _init in the braces of an aggregate. `lfields` are the stored fields of the
    /// declaration `e` was checked against, one of `several` that serve or the
    /// only one.
    priv fn _aggregate(self,
                       e:        *Expr,
                       fields:   FrozenList<InitField>,
                       lfields:  FrozenList<*FieldDecl>,
                       const ty: string,
                       several:  bool) {
        // The class of an instance that keeps a field unset is no aggregate: it
        // builds through its reserved constructor and takes each value in the
        // order written, in a closure of its own: a value that is a block defines
        // its labels in both forms.
        var both = serves_unset(e)
        if both {
            var r = LowerTargets::raw_flags_var() + "r"
            var u = Speller::_member_type(
                ty,
                true,
                LowerTargets::unset_ctor_tag(),
                "",
            ) + "{}"
            self._cg->out()->spell(
                e->range,
                "[&]() -> " + ty.copy() + " { if constexpr (" + self._spell.has_unset_ctor(
                    ty,
                ) + ") { return [&]() -> " + ty.copy() + " { " + ty.copy() + " " + r.copy() + "(" + u + "); ",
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

                        self._brace_value(e, f, lfields[fi], ty)
                        self._cg->out()->spell(f->range, "; ")
                    }
                }
            }

            self._cg->out()->spell(
                e->range,
                "return " + r + "; }(); } else { return ",
            )
        }

        self._cg->out()->spell(e->range, ty.copy() + "{")
        var *c?   = canon_unqual(e->type_)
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
                if in_braces(e) || several {
                    self._brace_value(e, f, fd, ty)
                } else {
                    self._field_init(f, fd)
                }
            }
        }

        self._cg->out()->spell(e->range, if (both) => ("}; } }()") else => "}")
    }

    /// _field_init for `e`, braces on a dependent record type `ty`. The field may have
    /// another type at the instance than `fd` (_own_number), and so may the
    /// elements of an array.
    priv fn _brace_value(self, e: *Expr, f: *InitField, fd: *FieldDecl, const ty: string) {
        var *p?   = self._strip(f->value)
        var kinds = self._field_kinds
        self._field_kinds = self._kinds_of(e->type_, self._spell.leaf(fd))
        if p != &null && isa_and_present<BuiltinType>(canon_unqual(p->type_)) {
            self._own_number(
                f->range,
                unwrap!(p),
                f->typed,
                fd->type_,
                fd,
                self._elements_type(fd, ty),
            )
        } else {
            self._field_init(f, fd, self._elements_type(fd, ty))
        }

        self._field_kinds = kinds
    }

    /// The number `e` for a part of type `own` at the instance: it goes in only
    /// where that type holds it (LowerTargets::memberwise_to). `typed`, `want`
    /// and `fd` as in _slot_value.
    priv fn _own_number(self,
                        at:        SourceRange,
                        e:         *Expr,
                        typed:     *Expr?,
                        want:      *Type?,
                        fd:        *FieldDecl?,
                        const own: string) {
        if field_choice(e) != &null {
            var *u? = dyn_cast<UnaryOperatorExpr>(e)
            self.emit(if (u != &null && u->deferred) => (u->operand) else => e)
            return
        }

        var plain = self._plain_number(e, typed, own)
        if plain.size() > 0 {
            self._cg->out()->spell(
                e->range,
                "static_cast<" + own + ">(" + plain + ")",
            )

            return
        }

        // C++ works a type narrower than int out as an int: cast back first
        if self._fits_as_is(e, typed) {
            self._cg->out()->spell(
                e->range,
                "static_cast<" + own + ">(static_cast<" + self._spell._type(
                    canon_unqual(e->type_),
                ) + ">(",
            )

            self._value(e, e->type_)
            self._cg->out()->spell(e->range, "))")
            return
        }

        self._cg->out()->spell(
            at,
            "static_cast<" + own + ">(::" + LowerTargets::later_now() + "(::" + LowerTargets::memberwise_to() + "<" + own + ">(",
        )

        self._slot_value(e, typed, want, fd, true, false)
        self._cg->out()->spell(at, ")))")
    }

    /// The type the value `n` of a field (IfExpr::field_of) has at the instance.
    priv fn _choice_type(self, n: *IfExpr) -> string {
        return self._elements_type(
            cast<FieldDecl>(unwrap!(n->field)),
            self._spell._type(n->field_of),
        )
    }

    /// The value `n` of a field in the type the field has at the instance
    /// (IfExpr::field_of), a value of that type.
    ///
    ///   ({ K __kf; if constexpr (__is_same(decltype(__kf), float)) { __kf = f<float>(x); } else { __kf = f<int>(x); } __kf; })
    ///
    /// `if constexpr`: the arm of another type may call what cannot be
    /// instantiated, so what it names is spelled over the type chosen by
    /// (Speller::arm_of): `f<typename ::__kairo_named_when<float, K>::type>(x)`.
    /// A class need not be made and then assigned, so where one
    /// serves (IfExpr::in_class) a closure returns the value instead.
    /// No arm makes a temporary whose destructor is seen to run: it would end
    /// with the arm (IfExpr::open).
    prot fn _field_choice(self, n: *IfExpr) {
        var *fd   = cast<FieldDecl>(unwrap!(n->field))
        var own   = self._choice_type(n)
        var *s    = self._cg->out()
        var kinds = self._field_kinds
        var ns    = self._ns_init
        self._field_kinds = self._kinds_of(n->field_of, self._spell.leaf(fd))
        var is_  = own.copy()
        var give = "return "
        if n->in_class {
            s->spell(
                n->range,
                LowerTargets::closure_head(
                    if (ns) => ("[]") else => "[&]",
                    "",
                    self._cg->opts.unwind,
                    own,
                ),
            )

            self._ns_init = false
        } else {
            self._form_open(n->range)
            s->spell(n->range, own + " __kf; ")
            is_  = "decltype(__kf)"
            give = "__kf = "
        }

        var outer = self._spell.arm_of.copy()
        self._spell.arm_of = is_.copy()
        var plain: string = ""
        for var i: usize = 0; i < n->open.size(); ++i {
            plain += " && __is_trivially_destructible(" + self._spell._type(
                n->open[i],
            ) + ")"
        }

        for var i: usize = 0; i < n->numbers.size(); ++i {
            var *arm = n->arm(i)
            s->spell(
                arm->range,
                "if constexpr (__is_same(" + is_ + ", " + self._spell._type(
                    n->numbers[i],
                ) + ")" + plain + ") { " + give + "static_cast<" + is_ + ">(",
            )

            self._value(arm, n->numbers[i])
            s->spell(arm->range, "); } else ")
        }

        self._spell.arm_of = outer
        var *e = n->else_expr
        s->spell(e->range, "{ " + give)
        if isa_and_present<BuiltinType>(canon_unqual(e->type_)) {
            var whole: *FieldDecl? = fd
            var want               = fd->type_
            if isa_and_present<FixedArrayType>(canon_unqual(want)) {
                whole = &null
                want  = EmitIR::_leaf_type(want)
            }

            self._own_number(e->range, unwrap!(self._strip(e)), n->typed, want, whole, is_)
        } else {
            self._value(e, EmitIR::_leaf_type(fd->type_))
        }

        s->spell(e->range, "; } ")
        self._field_kinds = kinds
        if n->in_class {
            self._ns_init = ns
            s->spell(n->range, "}()")
            return
        }

        self._form_value(n->range)
        s->spell(n->range, "__kf;")
        self._form_close(n->range)
    }

    /// The value written field `f` gives field `fd`. An array member takes
    /// bare braces, as a declarator does (_var_decl): C++ cannot initialize
    /// one from the `__kairo_array<T, N>{...}` prvalue _value would spell. `own`
    /// as in _init_list.
    priv fn _field_init(self, f: *InitField, fd: *FieldDecl, const own: string = "") {
        var fc: *Type? = null
        if fd->type_ != &null && unwrap!(fd->type_)->canonical != &null {
            fc = canon_unqual(unwrap!(fd->type_)->canonical)
        }

        var *il? = dyn_cast_if_present<InitListExpr>(f->value)
        if il != &null && fc != &null && fc->kind == TypeKind::FixedArrayType {
            self._init_list(il, true, own, f->typed)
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

        var *layout? = Speller::checked_layout(
            cast<RecordType>(unwrap!(c)),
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
        if !n->in_closure() {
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
        var *c? = field_choice(v)
        self._in_later(
            v->range,
            if (c != &null) => (self._choice_type(unwrap!(c))) else => self._spell.value_decl(t, ""),
            fn () { self._value(v, t) },
        )
    }

    /// `body`, a value of the type spelled `ty`, in that closure.
    priv fn _in_later(self, at: SourceRange, const ty: string, body: fn()) {
        self._cg->out()->spell(
            at,
            "::" + LowerTargets::later() + "{" + self._value_closure(ty),
        )

        // the closure's body is a block scope, as a payload's is
        var saved_ns = self._ns_init
        self._ns_init = false
        body()
        self._ns_init = saved_ns
        self._cg->out()->spell(at, "; }}")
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
    priv fn _memberwise(self,
                        e:        *Expr,
                        fields:   FrozenList<InitField>,
                        layout:   *Decl,
                        const ty: string) {
        var mw = Speller::_member_type(
            ty,
            true,
            LowerTargets::memberwise_tag(),
            "",
        ) + "{}"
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

            self._slot_values(
                unwrap!(f),
                fd,
                ty,
                false,
                self._read_first(fields, lfields, fd),
            )
        }

        self._cg->out()->spell(e->range, "}")
    }

    /// Braces on a dependent type whose class differs per instance
    /// (Speller::asked_head): the values the braces give, in the order this
    /// declaration stores its fields, which every other agrees on for the
    /// ones that have an order to keep (SequenceLowering).
    priv fn _asked(self, e: *Expr, fields: FrozenList<InitField>, layout: *Decl, const ty: string) {
        var lfields              = decl_stored_fields(layout)
        var given:  [*FieldDecl]
        var parts:  [string]
        var whole:  [bool]
        for var fi: usize = 0; fi < lfields.size(); ++fi {
            var *fd = lfields[fi]
            if Speller::memberwise_slots(fd) == 0 {
                continue
            }

            var *f?     = self._named_field(fields, self._spell.leaf(fd))
            var written = f != &null
            var part = if (written) => ("") else => self._spell.unset_part(e->type_, fd)
            if !written && part.size() == 0 {
                continue
            }

            if written && Speller::param_array_field(fd) {
                self._ice(
                    e->range,
                    "EmitIR: a value in generic braces for an array field sized by a value parameter, which only an aggregate's braces take; ZstLowering marks it",
                )
            }

            given.push(fd)
            parts.push(part)
            whole.push(f != &null && self._one_value(e, unwrap!(f), fd))
        }

        // The head owns the bytes ahead of the values only: one of a value's own
        // tokens would leave a warning there on another line.
        var at = e->range
        for var i: usize = 0; i < fields.size(); ++i {
            var first = fields.get(i)->range.start
            if first.raw() > at.start.raw() && first.raw() < at.end.raw() {
                at = SourceRange::from_bounds(at.start, first)
            }
        }

        self._cg->out()->spell(
            at,
            self._spell.asked_head(ty, given, parts, whole),
        )

        for var i: usize = 0; i < given.size(); ++i {
            var *f? = self._named_field(fields, self._spell.leaf(given[i]))
            if f == &null {
                continue
            }

            if whole[i] {
                self._whole_field(e, unwrap!(f), given[i])
                continue
            }

            self._slot_values(
                unwrap!(f),
                given[i],
                ty,
                true,
                self._read_first(fields, lfields, given[i]),
            )
        }

        self._cg->out()->spell(e->range, "})")
    }

    /// A constructor reads a place it is given after all of its arguments have
    /// run, so one that a later value may change is copied where it stands:
    /// whether the value `fields` has for `fd` is one. The values run in the
    /// order of `stored`, the record's fields; an array's elements too.
    priv fn _read_first(self,
                        fields: FrozenList<InitField>,
                        stored: FrozenList<*FieldDecl>,
                        fd:     *FieldDecl) -> bool {
        var past = false
        for var i: usize = 0; i < stored.size(); ++i {
            var here = stored[i] == fd
            var *f? = if (here || past) => (self._named_field(
                          fields,
                          self._spell.leaf(stored[i]),
                      ))
                      else => &null
            if f != &null && EmitIR::_runs_here(f->value, here) {
                return true
            }

            past = past || here
        }

        return false
    }

    /// The values `f` gives the slots of field `fd` of record `ty`, a comma
    /// before each; with `copy` a place is read here, and not by the class.
    /// `ask`: each instance has a class of its own to take them (_asked).
    priv fn _slot_values(self,
                         f:        *InitField,
                         fd:       *FieldDecl,
                         const ty: string,
                         ask:      bool,
                         copy:     bool) {
        var *fc? = if (fd->type_ != &null && unwrap!(fd->type_)->canonical != &null) => (canon_unqual(
                       unwrap!(fd->type_)->canonical,
                   ))
                   else => &null
        if isa_and_present<FixedArrayType>(fc) {
            self._memberwise_leaves(
                f->value,
                f->typed,
                unwrap!(fc),
                ty,
                f->range,
                ask,
                copy,
            )

            return
        }

        self._cg->out()->spell(f->range, ",")
        var refs = isa_and_present<CXXLValueRefType>(fc) || isa_and_present<CXXRValueRefType>(fc)
        self._slot_value(f->value, f->typed, fd->type_, fd, ask, copy && !refs)
    }

    /// One slot's value `e`, for a field or an element of type `want`; `fd` the
    /// field when it is not an array's. `typed` is what X typed for it
    /// (InitField::typed), `ask` and `copy` are _slot_values'.
    priv fn _slot_value(self,
                        e:     *Expr?,
                        typed: *Expr?,
                        want:  *Type?,
                        fd:    *FieldDecl?,
                        ask:   bool,
                        copy:  bool) {
        var *p? = self._strip(e)
        if field_choice(p) != &null {
            self.emit(unwrap!(p))
            return
        }

        // a field's type is as written, and the tests below ask what kind it is
        var *to? = if (want != &null && unwrap!(want)->canonical != &null) => (unwrap!(want)->canonical)
                   else => want
        var num = p != &null
            && (ask || isa<UnaryOperatorExpr>(p) && cast<UnaryOperatorExpr>(p)->deferred)
            && Speller::number_slot(p->type_, to)
        var count = 0 as usize
        var marks = if (ask && num) => (self._number_marks(
                        if (typed != &null) => (typed) else => p,
                        &count,
                    ))
                    else => ""
        if count > 0 && self._constant_slot(unwrap!(p), marks, count) {
            return
        }

        if marks.size() > 0 {
            self._cg->out()->spell(
                unwrap!(p)->range,
                "::" + LowerTargets::memberwise_as() + "<" + marks.copy() + ">(",
            )
        }

        // C++ works a type narrower than int out as an int, which is not the
        // field's own type: cast back. A deferred value is returned as its type.
        if self._unreferable(p)
            || copy && self._read_as_is(p, to)
            || ask
                && num
                && !unwrap!(p)->is_lvalue()
                && !(isa<UnaryOperatorExpr>(p) && cast<UnaryOperatorExpr>(p)->deferred) {
            self._copied_out(unwrap!(p))
        } else if num {
            self._value(p, unwrap!(p)->type_)
        } else if fd != &null {
            self._field_value(e, to, fd)
        } else {
            self._value(e, to)
        }

        if marks.size() > 0 {
            self._cg->out()->spell(unwrap!(p)->range, ")")
        }
    }

    /// The number `e`, made of `marks` (_number_marks), whose untyped constants
    /// stand alone or in an arm of an `if` or a `match` or at the end of a
    /// block, for whichever declaration serves the instance: which constant it
    /// is now, and each constant worked out in the type of the field that takes
    /// it, as in braces on a concrete type. In the type of this declaration's
    /// field it would be rounded or wrapped for another. False, with nothing
    /// written, where fewer than `count` constants are in reach: a `try` stores
    /// the value of its arm, and a value run ahead of the braces has a name.
    priv fn _constant_slot(self, e: *Expr, const marks: string, count: usize) -> bool {
        var *u?           = dyn_cast<UnaryOperatorExpr>(e)
        var later         = u != &null && u->deferred
        var *v            = if (later) => (unwrap!(u)->operand) else => e
        var ways: [*Expr]
        self._ways(v, &ways)
        if ways.size() < count {
            return false
        }

        var *s     = self._cg->out()
        var own    = self._spell._type(Speller::strip_ref(e->type_))
        var *held? = self._way_type
        var next   = self._way_next
        self._way_type = e->type_
        self._way_next = 0
        s->spell(
            e->range,
            "::" + LowerTargets::memberwise_as() + "<" + marks + ">(::" + LowerTargets::memberwise_const() + "{",
        )

        if later {
            self._in_later(
                e->range,
                self._way_text(),
                fn () { self._choice(v) },
            )
        } else {
            self._choice(v)
        }

        self._way_type = held
        self._way_next = next
        s->spell(
            e->range,
            ", []([[maybe_unused]] auto* __kp, [[maybe_unused]] int __ki) { using __kt = __remove_pointer(decltype(__kp)); ",
        )

        for var i: usize = 0; i < ways.size(); ++i {
            var said = ""
            var flt  = ""
            var int_ = ""
            self._constant(ways[i], &said, &flt, &int_)
            if i + 1 < ways.size() {
                s->spell(e->range, f"if (__ki == {i + 1}) ")
            }

            // a type without the operators of the constant gets the number of this one
            var less = ""
            if flt.size() == 0 {
                less = " || !__is_integral(__kt)"
            }

            if EmitIR::_only(false) in said {
                less += " || (__is_integral(__kt) && !__is_signed(__kt))"
            }

            s->spell(
                e->range,
                "{ if constexpr (__is_same(__kt, " + own + ")" + less + ") { return static_cast<__kt>(static_cast<" + own + ">(",
            )

            self._value(ways[i], e->type_)
            s->spell(
                e->range,
                ")); } else if constexpr (!__is_integral(__kt)) { return " + EmitIR::_or_zero(
                    flt,
                ) + "; } else { return " + EmitIR::_or_zero(int_) + "; } } ",
            )
        }

        s->spell(e->range, "}})")
        return true
    }

    /// The text `v` as a `__kt` of _constant_slot, 0 for none: a type a mark
    /// refuses.
    priv static fn _or_zero(const v: string) -> string {
        return "static_cast<__kt>(" + (if (v.size() == 0) => ("0") else => v.copy()) + ")"
    }

    /// The untyped constants `e` can come to, in the order of its arms, into
    /// `ways`.
    priv fn _ways(self, e: *Expr?, ways: *[*Expr]) {
        var *x?            = given_value(e, false)
        var arms: [*Expr?]
        if isa_and_present<IfExpr>(x) && value_arms_of(unwrap!(x), &arms) {
            for var i: usize = 0; i < arms.size(); ++i {
                self._ways(arms[i], ways)
            }

            return
        }

        var said = ""
        var flt  = ""
        var int_ = ""
        if self._constant(x, &said, &flt, &int_) {
            ways->push(unwrap!(x))
        }
    }

    /// Adds the mark `m`, "" for none, to the list `marks`.
    priv static fn _mark(marks: *string, const m: string) {
        if marks->size() > 0 && m.size() > 0 {
            *marks += ", "
        }

        *marks += m
    }

    /// `e` as the memberwise_choice of _constant_slot, its constants counted in
    /// the order of _ways. An arm that is none is a value of the type _way_type,
    /// and read here.
    priv fn _choice(self, e: *Expr?) {
        var *s  = self._cg->out()
        var *x? = given_value(e, true)
        var at  = unwrap!(e)->range
        if isa_and_present<IfExpr>(x) {
            var *n = cast<IfExpr>(unwrap!(x))
            s->spell(at, "(")
            self.emit(n->condition)
            s->spell(at, " ? ")
            self._choice(n->then_expr)
            for var i: usize = 0; i < n->else_ifs.size(); ++i {
                s->spell(at, " : ")
                self.emit(n->else_ifs.get(i)->condition)
                s->spell(at, " ? ")
                self._choice(n->else_ifs.get(i)->body)
            }

            s->spell(at, " : ")
            self._choice(n->else_expr)
            s->spell(at, ")")
            return
        }

        if isa_and_present<StmtExpr>(x) {
            var ways: [*Expr]
            self._ways(x, &ways)
            if ways.size() > 0 {
                var *se    = cast<StmtExpr>(unwrap!(x))
                var *tail? = self._way_tail
                self._way_tail = stmt_expr_value(se, true)
                self._stmt_expr(se)
                self._way_tail = tail
                return
            }
        }

        var said = ""
        var flt  = ""
        var int_ = ""
        var open = self._way_text() + "{"
        if self._constant(x, &said, &flt, &int_) {
            var n = self._way_next + 1
            self._way_next = n
            s->spell(at, open + f"{n}, " + "{}}")
            return
        }

        s->spell(
            at,
            open + "0, static_cast<" + self._spell._type(
                Speller::strip_ref(self._way_type),
            ) + ">(",
        )

        self._if_arm(e, self._way_type)
        s->spell(at, ")}")
    }

    /// The memberwise_choice of a number of type _way_type.
    prot fn _way_text(self) -> string {
        return "::" + LowerTargets::memberwise_choice() + "<" + self._spell._type(
            Speller::strip_ref(self._way_type),
        ) + ">"
    }

    /// The value statement `s` of a block, read: a constant of _constant_slot,
    /// or its value.
    prot fn _block_value(self, s: *ExpressionStmt) {
        if s == self._way_tail {
            self._choice(s->expr)
        } else {
            self.emit(s->expr)
        }
    }

    /// `e` is an untyped literal or arithmetic over such literals alone. Adds
    /// what it is made of to `marks` (LowerTargets::memberwise_as) and gives its
    /// text in the type `__kt` of _constant_slot: `flt` for a float, with C++'s
    /// own operators, and `int_` for an integer; "" where a mark refuses such
    /// a type.
    priv fn _constant(self, e: *Expr?, marks: *string, flt: *string, int_: *string) -> bool {
        var *x? = given_value(e, true)
        if x == &null {
            return false
        }

        var a = ArgInfo()
        if literal_shape_of(self._cg->ctx, unwrap!(x), &a) {
            // the shape of a negated fraction does not say so
            a.lit_neg = isa<UnaryOperatorExpr>(x)
            return self._literal(&a, marks, flt, int_)
        }

        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(x)
        if u != &null {
            var flip = u->op_token.kind == TokenKind::OpTilde
            if u->resolved_op != &null
                || !flip && u->op_token.kind != TokenKind::OpMinus
                || !self._constant(u->operand, marks, flt, int_) {
                return false
            }

            EmitIR::_mark(marks, EmitIR::_only(flip))
            *flt = if (flip || flt->size() == 0) => ("") else => "(-" + *flt + ")"
            *int_ = EmitIR::_op(if (flip) => 9 else => 8, *int_, *int_)
            return true
        }

        var *b? = dyn_cast_if_present<BinaryOperatorExpr>(x)
        if b == &null || b->resolved_op != &null {
            return false
        }

        var op_ = number_operator(b->op_token.kind)
        var rf  = ""
        var ri  = ""
        if op_ < 0
            || op_ > 9 && !literal_result_of(b->rhs, &a)
            || !self._constant(b->lhs, marks, flt, int_)
            || !self._constant(b->rhs, marks, &rf, &ri) {
            return false
        }

        // a divisor wraps to 0 in an integer no wider than its zero low bits
        if (op_ == 3 || op_ == 4) && ri.size() > 0 {
            var *by = unwrap!(given_value(b->rhs, true))
            var d   = ArgInfo()
            var one = literal_shape_of(self._cg->ctx, by, &d)
            var some = (one || literal_result_of(by, &d)) && (d.lit_lo != 0 || d.lit_hi != 0)
            if !some {
                EmitIR::_mark(
                    marks,
                    "::" + LowerTargets::memberwise_frac() + "<2, 3>",
                )

                ri = ""
            } else if !one {
                var low: u64 = 0
                while ((d.lit_lo >> low) & 1) == 0 {
                    ++low
                }

                EmitIR::_mark(
                    marks,
                    if (low > 0) => (EmitIR::_only(false, low)) else => "",
                )
            }
        }

        if op_ > 3 {
            EmitIR::_mark(marks, EmitIR::_only(true, a.lit_lo))
        }

        *flt = if (op_ > 3 || flt->size() == 0 || rf.size() == 0) => ("")
               else => "(" + *flt + (     if (op_ == 0) => (" + ")
                                     else if (op_ == 1) => " - "
                                     else if (op_ == 2) => " * "
                                     else => " / ") + rf + ")"
        *int_ = EmitIR::_op(op_, *int_, ri)
        return true
    }

    /// Integer texts `a` and `b` under operator `k`; "" where one is none.
    priv static fn _op(k: i32, const a: string, const b: string) -> string {
        return if (a.size() == 0 || b.size() == 0) => ("")
               else => "::" + LowerTargets::memberwise_op() + f"<__kt, {k}>(" + a + ", " + b + ")"
    }

    /// The memberwise_only mark `<integers, count>`.
    priv static fn _only(integers: bool, count: u64 = 0) -> string {
        return "::" + LowerTargets::memberwise_only() + f"<{integers}, {count}>"
    }

    /// _constant for the literal `a`. One with no digits (a limit, `f32::MAX`)
    /// has a type and is none.
    priv fn _literal(self, a: *ArgInfo, marks: *string, flt: *string, int_: *string) -> bool {
        var zero = a->lit_lo == 0 && a->lit_hi == 0
        if a->lit == LitKind::Int && !a->lit_big && a->lit_hi >> 63 == 0 {
            var neg = if (a->lit_neg && !zero) => ("true") else => "false"
            EmitIR::_mark(
                marks,
                "::" + LowerTargets::memberwise_int() + "<" + neg + f", {a->lit_hi}ull, {a->lit_lo}ull>",
            )

            var v = self._int_text(&null, a->lit_hi, a->lit_lo, a->lit_neg)
            if a->lit_hi != 0 || a->lit_lo >> 63 != 0 {
                v = "static_cast<" + builtin_info(BuiltinKind::I128)->cxx.copy() + ">(" + v + ")"
            }

            *int_ = "static_cast<__kt>(" + v + ")"
            // -0 is a float's negative zero, which no integer is
            *flt = if (a->lit_neg && zero) => ("(-static_cast<__kt>(0))") else => int_->copy()
            return true
        }

        if a->lit != LitKind::Int && a->lit != LitKind::Float || a->lit_text.size() == 0 {
            return false
        }

        // the text a type cannot hold is 0 there: too small, or refused
        var size = 16
        if literal_fits_float(a->lit_text, BuiltinKind::F16, false) {
            size = 2
        } else if literal_fits_float(a->lit_text, BuiltinKind::BF16, false) {
            size = 3
        } else if literal_fits_float(a->lit_text, BuiltinKind::F32, false) {
            size = 4
        } else if literal_fits_float(a->lit_text, BuiltinKind::F64, false) {
            size = 8
        }

        var quad = self._cg->ctx->target_has_f128()
        var wide = (if (size < 16) => 1 else => 0) + (if (quad) => 2 else => 0)
        EmitIR::_mark(
            marks,
            "::" + LowerTargets::memberwise_frac() + f"<{size}, {wide}>",
        )

        var d = EmitIR::_float_text(a->lit_text, BuiltinKind::F64)
        *flt = "::" + LowerTargets::memberwise_frac_at() + "<__kt>(" + d + ", " + EmitIR::_float_text(
            a->lit_text,
            BuiltinKind::F32,
        ) + "f, " + d + f"L, \"{a->lit_text}\", {a->lit_text.size()}"
        // the last is what a `long double` gets where that is its type
        *flt += ", " + (if (quad) => (EmitIR::_float_text(
                            a->lit_text,
                            BuiltinKind::F128,
                        ) + "Q")
                        else => d + "L")

        *flt += ")"
        if a->lit_neg {
            *flt = "(-" + *flt + ")"
        }

        *int_ = ""
        return true
    }

    /// Number text `digits` for a literal of `k`, 0 where it is out of the range
    /// of `k`.
    priv static fn _float_text(const digits: string, k: BuiltinKind) -> string {
        return if (round_literal_at(digits, k) == LiteralRound::Finite) => (digits.copy())
               else => "0.0"
    }

    /// What number `e` is made of (LowerTargets::memberwise_as): the literals of a
    /// constant, for an `if`, `match` or `try` those of its arms and the type of an
    /// arm with none, and for any other operator _operator_marks. "" for any other
    /// number: its type says it all. Adds the number of its constants to `count`.
    priv fn _number_marks(self, e: *Expr?, count: *usize) -> string {
        var *x? = given_value(e, false)
        if isa_and_present<StmtExpr>(x) && cast<StmtExpr>(unwrap!(x))->tried != &null {
            x = cast<StmtExpr>(unwrap!(x))->tried
        }

        if x == &null {
            return ""
        }

        var said = ""
        var flt  = ""
        var int_ = ""
        if self._constant(x, &said, &flt, &int_) {
            *count += 1
            return said
        }

        var leaves: [*Expr]
        if number_leaves(self._cg->ctx, x, &leaves) {
            return self._operator_marks(unwrap!(x), &leaves)
        }

        var arms: [*Expr?]
        if !value_arms_of(unwrap!(x), &arms) {
            return ""
        }

        for var i: usize = 0; i < arms.size(); ++i {
            var *arm? = arms[i]
            var m     = self._number_marks(arm, count)
            // a block arm, and one that leaves, gives no value
            if m.size() == 0 && arm != &null && Speller::number_slot(arm->type_, arm->type_) {
                m = self._spell._type(arm->type_)
            }

            EmitIR::_mark(&said, m)
        }

        return said
    }

    /// The marks of the operator `x` that is no constant, those of `leaves`
    /// (number_leaves): a field that takes each of them takes `x`, worked out in
    /// the type it has. "" where a leaf has that type: it says it all.
    priv fn _operator_marks(self, x: *Expr, leaves: *[*Expr]) -> string {
        var *t?  = Speller::strip_ref(x->type_)
        var said = EmitIR::_only(false, 1)
        for var i: usize = 0; i < leaves->size(); ++i {
            var *leaf = (*leaves)[i]
            var a     = ArgInfo()
            var flt   = ""
            var int_  = ""
            if literal_shape_of(self._cg->ctx, leaf, &a) {
                self._constant(leaf, &said, &flt, &int_)
            } else if Speller::strip_ref(leaf->type_) == t {
                return ""
            } else if Speller::number_slot(leaf->type_, leaf->type_) {
                EmitIR::_mark(
                    &said,
                    self._spell._type(Speller::strip_ref(leaf->type_)),
                )
            }
        }

        return said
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

    /// No reference binds the place `e` safely, so the memberwise
    /// constructor cannot read it: a bit-field, a lane, or a field a packed
    /// record may hold unaligned.
    priv fn _unreferable(self, e: *Expr?) -> bool {
        if self._lane_place(e) != &null || self._bitfield_chain(e) != &null {
            return true
        }

        // a class value is moved or copied by its own functions, which take
        // a reference wherever it stands
        var *c? = dyn_cast_if_present<ChainExpr>(e)
        if c == &null || self._class_typed(c->type_) {
            return false
        }

        for var i: usize = 0; i < c->steps.size(); ++i {
            var *f? = dyn_cast_if_present<FieldDecl>(
                c->steps.get(i)->resolved_decl,
            )

            if f != &null
                && f->semantic_dc != &null
                && AttrFacts::is_packed(unwrap!(f->semantic_dc)->owner_decl()) {
                return true
            }
        }

        return false
    }

    /// `t` is a class or a nullable, not a number, a pointer or a plain enum.
    priv fn _class_typed(self, t: *Type?) -> bool {
        var *c? = canon_unqual(t)
        var *r? = dyn_cast_if_present<RecordType>(c)
        if r == &null {
            return isa_and_present<NullableType>(c)
        }

        var *en? = dyn_cast_if_present<EnumDecl>(decl_pattern(r->decl))
        return en == &null || en->is_adt
    }

    /// The value in place `e`, a copy.
    priv fn _copied_out(self, e: *Expr) {
        self._cg->out()->spell(
            e->range,
            "static_cast<" + self._spell._type(e->type_) + ">(",
        )

        self._value(e, e->type_)
        self._cg->out()->spell(e->range, ")")
    }

    /// `e` is a place, or an `if` that picks one, whose value a field of type
    /// `want` takes with no conversion that would already read it (_value). A
    /// moved place is not one: the field is moved from it, once every value a
    /// move has to wait for has run (SequenceLowering::_bind_leaving).
    priv fn _read_as_is(self, e: *Expr?, want: *Type?) -> bool {
        if e == &null {
            return false
        }

        // a number `o ?? i` gives has the inside of a nullable for an arm,
        // which if_of_lvalues takes for no place; the copy of a value is free
        var any_const = false
        if !e->is_lvalue()
            && !if_of_lvalues(e, e->type_, &any_const)
            && (!isa<IfExpr>(e) || self._class_typed(e->type_)) {
            return false
        }

        var *c? = canon_unqual(e->type_)
        return c != &null && (c == canon_unqual(want) || isa<BuiltinType>(c) || isa<PointerType>(c))
    }

    /// `v`, a value of braces, has an effect where it is written: it is not
    /// deferred to its field (ZstLowering). With `list` only an array
    /// literal's elements count, which run after its first.
    priv static fn _runs_here(v: *Expr?, list: bool) -> bool {
        var *il? = dyn_cast_if_present<InitListExpr>(v)
        if il != &null {
            for var i: usize = 0; i < il->elements.size(); ++i {
                if EmitIR::_runs_here(il->elements[i], false) {
                    return true
                }
            }

            return false
        }

        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(v)
        return !list && v != &null && !(u != &null && u->deferred) && !LowerSynth::pure(v)
    }

    /// The leaves of array type `t` from `v`, its list literal, row-major,
    /// each after a comma (_memberwise); the zero tag for each leaf past
    /// the literal's end. `[x; N]` is `x` in each of its N leaves. `typed`,
    /// `ask` and `copy` as in _slot_value.
    priv fn _memberwise_leaves(self,
                               v:        *Expr?,
                               typed:    *Expr?,
                               t:        *Type,
                               const ty: string,
                               at:       SourceRange,
                               ask:      bool,
                               copy:     bool) {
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
            var w: *Expr? = null
            if il != &null && (i as usize) < il->length() {
                var from = if (il->repeat) => (0 as usize) else => i as usize
                x = il->elements[from]
                w = self._typed_element(typed, unwrap!(il), from)
            }

            if isa_and_present<FixedArrayType>(el) {
                self._memberwise_leaves(x, w, unwrap!(el), ty, at, ask, copy)
                continue
            }

            if x == &null {
                self._cg->out()->spell(
                    at,
                    ", " + Speller::_member_type(
                        ty,
                        true,
                        LowerTargets::memberwise_zero(),
                        "",
                    ) + "{}",
                )

                continue
            }

            self._cg->out()->spell(at, ",")
            var call = self._repeat_call(unwrap!(x))
            if call.size() > 0 {
                self._cg->out()->spell(at, call)
                continue
            }

            self._slot_value(x, w, a->element, &null, ask, copy)
        }
    }
}
