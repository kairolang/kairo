/// --- The Kairo Project ----------------- Sema/Expand/PrimitiveLimit.k --- ///
///
/// `i32::MAX`, `f64::EPSILON`, `f32::INFINITY`, `u8::BITS`: each
/// primitive's associated constants, replaced by the literal they
/// are before anything resolves a name.
///
///   \detail
///     Nothing about a primitive's limits waits on resolution. A primitive
///     keyword is no name: it is in no table and cannot be shadowed
///     (CanonicalNodes.k, BuiltinKind), and every value follows from the
///     builtin table and the target (AST/PrimitiveLimits.k). So this runs
///     first in E, and every later pass sees a literal: `eval if` folding,
///     array lengths, ConstEval, purity, the C++ printer. Nothing downstream
///     knows limits exist.
///
///     What is minted:
///       an integer-valued limit   an IntegerLiteralExpr PINNED to its type
///                                 (as a suffix would pin it: `u64::MAX` is
///                                 a u64 in any context), wrapped `(-L)`
///                                 for a negative one, so `i64::MIN` is the
///                                 -literal shape C++ spells exactly;
///       a float-valued limit      a FloatingLiteralExpr pinned to its type
///                                 and tagged with the limit, which EmitIR
///                                 spells (an exact hex float, or clang's
///                                 `__builtin_inf*` / `__builtin_nan*`).
///
///     What is refused, here, at the spelling: a limit the type does not
///     have (`f8e4m3::INFINITY`: the FN format has none; `bool::MAX`), f80
///     where the target has no x87 long double (the same P003E as spelling
///     it as a type). A name that is no limit at all (`i32::FOO`)
///     is left alone for ChainBinding's "no member" error. In a file with
///     an `eval if` the refusal is filed (SemaContext::limit_refusals) and
///     EvalIfFolding reports it, unless its branch is discarded: an untaken
///     branch may name what this target lacks (`f80::MAX` under
///     `eval if defined!(__x86_64__)`). The node is poisoned either way.
///
///     A limit at the head of a longer chain (`f64::NAN.is_nan()`) is the
///     chain's base once minted, parenthesized, with the steps after it
///     applying to it.
///
///     A generic argument `Buf<u8::BITS>` parses as a type; it becomes the
///     TypeExpr a value argument is (`Buf<8>`), over the minted literal.
///
///     `T::MAX` on a generic parameter is not this pass's: T is no keyword.
///
///   Phase: EXPAND (before EvalIfFolding)
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::ASTSupport::FrozenList
import AST::Node::Base::Expr
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    builtin_for_token,
    builtin_info,
}
import AST::Node::Casting::{
    cast,
    isa,
    isa_and_present,
}
import AST::Node::Expressions::{
    ParenExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    FloatingLiteralExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
}
import AST::Node::Types::{
    ChainType,
    TypeExpr,
}
import AST::PrimitiveLimits::{
    PrimLimit,
    PrimLimitInt,
    PrimitiveLimits,
}
import AST::Visitor::ASTWriter::ASTWriter
import Diagnostic::Registry::DiagID
import Lexer::ImmBig::ImmBigInt
import Lexer::Immediate::Immediate
import Location::SourceRange::SourceRange
import Sema::SemaContext::{
    LimitRefusal,
    SemaContext,
}
import Sema::Type::TargetFeatures::has_float_format
import Support::FlagSet::FlagSet
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::{
    TokenKind,
    is_annotation,
}

/// Whether `b`'s `k` is a literal on this compile: the type has the limit,
/// and f80 is there only where the target's long double is x87.
priv fn has_literal(sc: *SemaContext, b: BuiltinKind, k: PrimLimit) -> bool {
    if !PrimitiveLimits::exists(b, k) {
        return false
    }

    return b != BuiltinKind::F80 || is_null_addr(sc->ctx) || sc->ctx->target_has_f80()
}

/// The note under "'T' has no 'X'": why the format lacks it.
priv fn why_missing(b: BuiltinKind, k: PrimLimit) -> string {
    if b == BuiltinKind::F8E4M3 && (k == PrimLimit::Infinity || k == PrimLimit::NegInfinity) {
        return "f8e4m3 is the E4M3FN format: it has no infinity, and overflow saturates to 448"
    }

    if b == BuiltinKind::Byte {
        return "a byte is not a number; it has only BITS"
    }

    if b == BuiltinKind::Bool {
        return "bool has no numeric limits"
    }

    if PrimitiveLimits::is_float_limit(k) {
        return f"'{PrimitiveLimits::name_of(k)}' is a float limit; integers have MIN, MAX and BITS"
    }

    return ""
}

/// The error for a limit `has_literal` refused, at its spelling.
pub fn report_refused_limit(sc: *SemaContext, range: SourceRange, b: BuiltinKind, k: PrimLimit) {
    if !PrimitiveLimits::exists(b, k) {
        var sp   = builtin_info(b)->spelling.copy()
        var name = PrimitiveLimits::name_of(k)
        var why  = why_missing(b, k)
        var d = sc->diag->report(
            DiagID::R024E,
            range.start,
            f"'{sp}' has no '{name}'",
        )

        d.first(range)
        if why != "" {
            d.note(range.start, why)
        }

        d.emit()
        return
    }

    // f80 where the target has no x87 long double.
    if !has_float_format(sc, b, range) {
        return
    }

    var *t = &sc->ctx->ci->target
    sc->diag->report(
        DiagID::P003E,
        range.start,
        f"'f80' is unavailable on '{t->describe()}': its 'long double' is {t->long_double_fmt_name}, not x87",
    ).first(range)->note(range.start, "see --explain P003E")->emit()
}

pub class PrimitiveLimitDesugar derives ASTWriter<PrimitiveLimitDesugar> {
    pub var sc:       *SemaContext
    pub var n_minted: usize        = 0

    fn PrimitiveLimitDesugar(self, sc: *SemaContext) {
        self.sc       = sc
        self.ctx      = sc->ctx // ASTWriter rebuilds lists in this arena.
        self.n_minted = 0
    }

    fn run(self) {
        if self.sc->tu == &null || !unwrap!(self.sc->tu)->has_prim_member {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<PrimitiveLimitDesugar>::run(self, run_tu)
    }

    fn transform_chain_expr(self, n: *ChainExpr) -> *Expr {
        var *out = ASTWriter<PrimitiveLimitDesugar>::transform_chain_expr(
            self,
            n,
        )

        if n->base == &null || !isa_and_present<NamedIdentExpr>(n->base) || n->steps.size() == 0 {
            return out
        }

        // `f64::NAN.is_nan()`, `i32::MAX.sq()`: the limit is the head of a
        // longer chain, so only the first step is the limit and the rest
        // apply to the literal. A second `::` step (`f64::MAX::x`)
        // is no member access of a value; it stays for ChainBinding's error.
        if n->steps.size() > 1 {
            var *nx = n->steps.get(1)
            if is_null_addr(nx) || nx->access_kind == ChainExpr::AccessKind::ColonColon {
                return out
            }
        }

        var *id = cast<NamedIdentExpr>(unwrap!(n->base))
        if !is_annotation(id->name.kind) || !id->generic_args.is_empty() {
            return out
        }

        var *st = n->steps.get(0)
        if is_null_addr(st) || st->name == &null || st->target != ChainExpr::StepTarget::Name {
            return out
        }

        if st->access_kind != ChainExpr::AccessKind::ColonColon || !st->generic_args.is_empty() {
            return out
        }

        var b = builtin_for_token(id->name.kind)
        if b == BuiltinKind::COUNT {
            return out
        }

        var k = PrimitiveLimits::of_name(
            self.sc->ctx->get_spelling(unwrap!(st->name)->name),
        )

        if k == PrimLimit::None { // ChainBinding: "no member".
            return out
        }

        if n->steps.size() == 1 {
            var *e? = self._mint(n->range, b, k)
            if e == &null {
                id->poison()
                n->poison()
                return n
            }

            return e
        }

        // The literal becomes the chain's base and the limit step drops out,
        // the shape `(f64::NAN).is_nan()` already has. Parenthesized, as a
        // negative integer limit already is, so the steps after it apply to
        // the whole literal. The steps stay in their arena array: the view
        // just starts one later.
        var lr    = SourceRange(n->range.start, st->range.end)
        var *lim? = self._mint(lr, b, k)
        if lim == &null {
            id->poison()
            n->poison()
            return n
        }

        if !isa<ParenExpr>(lim) {
            lim = ParenExpr::create(self.sc->ctx, lr, lim)
        }

        var rest = FrozenList<ChainExpr::Step>::empty()
        rest.from_raw(
            unsafe ((n->steps.get(0) as unsafe *ChainExpr::Step) + 1),
            n->steps.size() - 1,
        )

        n->base  = lim
        n->steps = rest
        return n
    }

    /// `Buf<u8::BITS>`: in an argument list a primitive's `::` path parses
    /// as a TYPE (`Vec<i32>` and `Buf<u8::BITS>` are one shape to the
    /// parser), and TypeResolution would call it a member of a primitive.
    /// A value argument is a TypeExpr over its expression, as `Buf<8>` is.
    fn transform_generic_arg(self, a: *ChainType::GenericArg) {
        ASTWriter<PrimitiveLimitDesugar>::transform_generic_arg(self, a)
        if is_null_addr(a->ty) || !isa<ChainType>(a->ty) {
            return
        }

        var *ct = cast<ChainType>(a->ty)
        if ct->segments.size() != 2 {
            return
        }

        var *s0 = ct->segments.get(0)
        var *s1 = ct->segments.get(1)
        if is_null_addr(s0)
            || is_null_addr(s1)
            || is_null_addr(s0->name)
            || is_null_addr(s1->name) {
            return
        }

        if !s0->generic_args.is_empty() || !s1->generic_args.is_empty() {
            return
        }

        var b = builtin_for_token(s0->name->name.kind)
        if b == BuiltinKind::COUNT {
            return
        }

        var k = PrimitiveLimits::of_name(
            self.sc->ctx->get_spelling(s1->name->name),
        )

        if k == PrimLimit::None {
            return
        }

        var *e? = self._mint(ct->range, b, k)
        if e == &null {
            ct->poison()
            return
        }

        a->ty = TypeExpr::create(self.sc->ctx, ct->range, e)
    }

    /// `b`'s `k` as the literal it is, or null when it has none here (the
    /// refusal is reported, or filed for EvalIfFolding to).
    priv fn _mint(self, range: SourceRange, b: BuiltinKind, k: PrimLimit) -> *Expr? {
        if !has_literal(self.sc, b, k) {
            if unwrap!(self.sc->tu)->has_eval_if {
                var r = LimitRefusal()
                r.range = range
                r.b     = b
                r.k     = k
                self.sc->limit_refusals.push(r)
            } else {
                report_refused_limit(self.sc, range, b, k)
            }

            return &null
        }

        var rk = PrimitiveLimits::result_kind(b, k)
        if PrimitiveLimits::is_float_valued(b, k) {
            return self._float(range, b, k)
        }

        var width          = builtin_info(b)->bits
        var storage: usize = 0
        var *bt?           = self.sc->builtin(b)
        if bt != &null {
            storage = bt->size_bits as usize // a builtin's width, <= 128
            if b == BuiltinKind::USize || b == BuiltinKind::ISize {
                width = storage
            }
        }

        return self._int(
            range,
            rk,
            PrimitiveLimits::int_value(b, k, width, storage),
        )
    }

    priv fn _int(self, range: SourceRange, rk: BuiltinKind, v: PrimLimitInt) -> *Expr {
        // Suffixed: a typed literal to every reader (overload ranking does
        // not defer it, EmitIR casts it to its type).
        var fl = FlagSet<Immediate::IntFlags, u8>(
            Immediate::IntFlags::HasSuffix,
        )

        // Wider than 128 bits: the magnitude in `big`, as the lexer holds a
        // literal that long, so range checks and EmitIR read one shape.
        var big: *ImmBigInt? = null
        if v.limbs > 2 {
            var *wide = @create ImmBigInt((v.limbs as usize) * 64)
            for var i: u32 = 0; i < v.limbs; ++i {
                wide->limbs[i as usize] = PrimitiveLimits::limb(v, i)
            }

            big = wide
            fl.set(Immediate::IntFlags::IsBig)
        }

        if !builtin_info(rk)->is_signed() {
            fl.set(Immediate::IntFlags::Unsigned)
        }

        var t = self.sc->imm_table()->int_token(
            range,
            PrimitiveLimits::limb(v, 0),
            PrimitiveLimits::limb(v, 1),
            (builtin_info(rk)->bits as u16),
            fl,
            big,
        )

        var *lit = IntegerLiteralExpr::create(self.sc->ctx, range, t)
        lit->pinned_kind = (rk as u8)
        self.n_minted += 1
        if !v.neg {
            return lit
        }

        var minus = Token()
        minus.kind  = TokenKind::OpMinus
        minus.range = range
        var *neg = UnaryOperatorExpr::create(
            self.sc->ctx,
            range,
            lit,
            minus,
            UnaryOperatorExpr::Fix::Prefix,
        )

        // Parenthesized: the chain was a primary, and `i32::MIN.abs()` must
        // stay the call on the negated value.
        return ParenExpr::create(self.sc->ctx, range, neg)
    }

    priv fn _float(self, range: SourceRange, b: BuiltinKind, k: PrimLimit) -> *Expr {
        var        *tbl = self.sc->imm_table()
        var        idx  = tbl->create<Immediate::FloatData>()
        var unsafe *d   = tbl->get<Immediate::FloatData>(idx)
        d->bits = (builtin_info(b)->bits as u32)
        d->base = 16
        // Suffixed and hex: typed, and no decimal digits to re-read.
        d->assign_flags(
            FlagSet<Immediate::FloatFlags, u8>(Immediate::FloatFlags::HasSuffix).plus(
                Immediate::FloatFlags::IsHex,
            ),
        )

        var t = Token()
        t.kind  = TokenKind::LitFloat
        t.range = range
        t.imm   = idx
        var *lit = FloatingLiteralExpr::create(self.sc->ctx, range, t)
        lit->pinned_kind = (b as u8)
        lit->limit       = (k as u8)
        self.n_minted += 1
        return lit
    }
}
