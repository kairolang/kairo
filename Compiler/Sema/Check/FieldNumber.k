/// --- The Kairo Project --------------------- Sema/Check/FieldNumber.k --- ///
///
/// The number a brace initializer of a generic body works out in the type of
/// one declaration's field, and hands to the wider field of another.
///
///   \detail
///     `1 + (if c => 0.2 else => 0.3)` has the type of the field it is written
///     for. In a generic body that is the field of the first declaration, and a
///     specialization's field gets the result converted: an f64 sum for an f256
///     field, an i32 that has wrapped for an i64 one. Braces on the concrete type
///     work the same expression out in the field they fill, so the two agree only
///     where no step can wrap or be rounded in the narrower type.
///
///     That is decided from the values each operand can have: a literal's own, one
///     for each arm of an `if`, a `match` or a `try`, and for a typed integer the
///     range of its type. What a generic function returns, and a typed fraction,
///     can be anything. An operator on constants and choices between them is
///     worked out in both types for each arm. Where that is another number, a field
///     and an element of a list take the one of the first declaration's type.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::Context::ASTContext::ASTContext
import AST::Context::DepLog::dep_log_current
import AST::ExprFacts::{
    callee_decl,
    callee_expr_decl,
    callee_generic_args,
    given_value,
    value_arms_of,
}
import AST::Node::Base::{
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    builtin_info,
    canon_unqual,
    float_precision,
}
import AST::Node::Casting::{
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    FunctionDecl,
    IntConst,
    VariableDecl,
}
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    CallExpr,
    StmtExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::FloatingLiteralExpr
import AST::Node::Types::NullableType
import AST::PrimitiveLimits::{
    PrimLimit,
    PrimitiveLimits,
}
import Sema::Check::ConstEval::ConstEval
import Sema::Check::EvalUsage::EvalUsageChecking
import Sema::Check::FloatFold::{
    float_at,
    float_zero,
    fold_float,
}
import Sema::Type::ArgumentDeduction::Deduction
import Sema::Type::OverloadResolution::{
    ArgInfo,
    LitKind,
    giving_arms_of,
    literal_shape_of,
    number_operator,
}
import Token::TokenKind::TokenKind

/// No whole number reaches it: a product of two below it is checked before it is
/// made, and their sum fits an i128.
eval WHOLE_LIMIT: i128 = 1 << 125

/// The most values a fraction is followed through, and the most different results
/// a constant with choices in it is worked out for.
pub eval MOST_TEXTS: usize = 256

/// Where a number of braces goes. A tuple is built of the numbers its own type has,
/// and takes no constant that is another number in it.
pub enum BracePart {
    Field,
    Element,
    Tuple,
}

/// The builtin type a field of type `t` or `t?` keeps its number in; null for
/// any other field.
fn number_type(t: *Type?) -> *BuiltinType? {
    var *n? = dyn_cast_if_present<NullableType>(canon_unqual(t))
    return dyn_cast_if_present<BuiltinType>(
        canon_unqual(if (n != &null) => (n->inner) else => t),
    )
}

/// The initializer of the `eval` or `const` variable `x` names.
fn named_init(x: *Expr) -> *Expr? {
    var *d? = callee_expr_decl(x)
    var *v? = dyn_cast_if_present<VariableDecl>(d)
    if v == &null || !v->is_const() {
        return &null
    }

    // the reader's result changes with the text of the initializer
    var unsafe *deps = dep_log_current()
    if deps != &null {
        deps->body(unwrap!(d) as usize as u64)
    }

    return v->init
}

/// `e` is untyped literals and operators on them alone: beside a typed number
/// it takes the type of that number. Nothing is run for it. With `ce` it is any
/// constant, or a choice between constants (EvalUsageChecking::is_known).
fn is_constant(ctx: *ASTContext, e: *Expr?, ce: *ConstEval? = &null) -> bool {
    var *x? = given_value(e, ce == &null)
    var a   = ArgInfo()
    if x == &null || literal_shape_of(ctx, unwrap!(x), &a) {
        return x != &null
    }

    if ce != &null {
        return ce->eval_int(x).ok || EvalUsageChecking(ce->sc).is_known(x)
    }

    var *u? = dyn_cast_if_present<UnaryOperatorExpr>(x)
    if u != &null {
        return u->resolved_op == &null && is_constant(ctx, u->operand)
    }

    var *b? = dyn_cast_if_present<BinaryOperatorExpr>(x)
    return b != &null
        && b->resolved_op == &null
        && is_constant(ctx, b->lhs)
        && is_constant(ctx, b->rhs)
}

/// A generic function typed by the field is called for `e`: it runs in the narrower
/// type whatever is done with its result.
fn calls_in_field_type(ctx: *ASTContext, e: *Expr?) -> bool {
    var *x? = given_value(e, false)
    if isa_and_present<CallExpr>(x) {
        return has_field_type(ctx, x)
    }

    var *u? = dyn_cast_if_present<UnaryOperatorExpr>(x)
    if u != &null {
        return calls_in_field_type(ctx, u->operand)
    }

    var *b? = dyn_cast_if_present<BinaryOperatorExpr>(x)
    if b != &null {
        return calls_in_field_type(ctx, b->lhs) || calls_in_field_type(ctx, b->rhs)
    }

    var arms: [*Expr?]
    if x != &null && value_arms_of(unwrap!(x), &arms) {
        for var i: usize = 0; i < arms.size(); ++i {
            if calls_in_field_type(ctx, arms[i]) {
                return true
            }
        }

        return false
    }

    var *s? = dyn_cast_if_present<StmtExpr>(x)
    return s != &null && calls_in_field_type(ctx, s->tried)
}

/// The number of a limit with no digits of its own, `f32::MAX`, "" for any other
/// literal. The sign of `-f32::MAX` is not in it.
fn limit_text(e: *Expr) -> string {
    var *u? = dyn_cast<UnaryOperatorExpr>(e)
    var *n? = dyn_cast_if_present<FloatingLiteralExpr>(
        if (u != &null) => (given_value(u->operand, false)) else => e,
    )

    var *t? = if (n != &null) => (number_type(n->type_)) else => &null
    return if (n != &null && t != &null && n->limit != 0) => (PrimitiveLimits::float_number(
               t->builtin,
               n->limit as PrimLimit,
           ))
           else => ""
}

/// The number `e` has the type of the field it is written for: a literal does,
/// and so does what is worked out from one where no typed number decides. A
/// generic function does when an argument that does gives it the type it returns.
pub fn has_field_type(ctx: *ASTContext, e: *Expr?) -> bool {
    var *x? = given_value(e, false)
    var a   = ArgInfo()
    if x == &null {
        return false
    }

    if literal_shape_of(ctx, unwrap!(x), &a) {
        return a.lit == LitKind::Int || a.lit == LitKind::Float
    }

    var *u? = dyn_cast_if_present<UnaryOperatorExpr>(x)
    if u != &null {
        return u->is_prefix()
            && u->resolved_op == &null
            && (u->op_token.kind == TokenKind::OpMinus || u->op_token.kind == TokenKind::OpTilde)
            && has_field_type(ctx, u->operand)
    }

    var *b? = dyn_cast_if_present<BinaryOperatorExpr>(x)
    if b != &null {
        var k = number_operator(b->op_token.kind)
        if b->resolved_op != &null || k < 0 {
            return false
        }

        var l = has_field_type(ctx, b->lhs)
        if k >= 10 {
            return l
        }

        var r = has_field_type(ctx, b->rhs)
        return l && (r || !is_constant(ctx, b->lhs)) || r && !is_constant(ctx, b->rhs)
    }

    var arms: [*Expr?]
    if value_arms_of(unwrap!(x), &arms) {
        for var i: usize = 0; i < arms.size(); ++i {
            if has_field_type(ctx, arms[i]) {
                return true
            }
        }

        return false
    }

    var *s? = dyn_cast_if_present<StmtExpr>(x)
    if s != &null {
        return has_field_type(ctx, s->tried)
    }

    var *c? = dyn_cast_if_present<CallExpr>(x)
    if c == &null {
        return false
    }

    var *f? = dyn_cast_if_present<FunctionDecl>(callee_decl(c))
    if f == &null || f->generic_params.size() == 0 {
        return false
    }

    var *written? = callee_generic_args(c->callee)
    var *gives?   = f->return_type
    if written != &null && written->size() != 0 || gives == &null || !gives->is_dependent() {
        return false
    }

    for var i: usize = 0; i < c->arg_map.size() && i < f->params.size(); ++i {
        var at      = c->arg_map[i]
        var *takes? = f->params[i]->type_
        if at >= 0
            && (at as usize) < c->args.size()
            && takes != &null
            && takes->is_dependent()
            && has_field_type(ctx, c->args[at as usize]) {
            return true
        }
    }

    return false
}

/// The whole numbers from `lo` to `hi`; `known` is false for any others.
struct Span {
    var known: bool = false
    var lo:    i128 = 0
    var hi:    i128 = 0
}

fn span_of(lo: i128, hi: i128) -> Span {
    return Span { known: true, lo: lo, hi: hi }
}

/// Every value of the integer `k` of `bits` bits, up to WHOLE_LIMIT for a 128-bit
/// one.
fn all_of(k: BuiltinKind, bits: usize) -> Span {
    var sign = builtin_info(k)->is_signed()
    if !builtin_info(k)->is_integer() || bits == 0 {
        return Span {}
    }

    var top = if (bits > 64) => (WHOLE_LIMIT)
              else => (1 as i128) << (if (sign) => (bits - 1) else => bits)
    return span_of(if (sign) => (-top) else => 0, top - 1)
}

/// `a * b`, or WHOLE_LIMIT where it is not below that.
fn product(a: i128, b: i128) -> i128 {
    var x = if (a < 0) => (-a) else => a
    var y = if (b < 0) => (-b) else => b
    return if (x != 0 && y >= WHOLE_LIMIT / x) => (WHOLE_LIMIT) else => a * b
}

/// The digits of `v`, which is within WHOLE_LIMIT.
fn digits(v: i128) -> string {
    var half = 1000000000000000000 as i128
    if v < half && v > -half {
        return f"{v as i64}"
    }

    var low = v % half
    var s   = digits(v / half)
    var t   = digits(if (low < 0) => (-low) else => low)
    for var i: usize = t.size(); i < 18; ++i {
        s.push_string("0")
    }

    s.push_string(t)
    return s
}

/// The number with the digits `s`.
fn number_at(const s: string) -> i128 {
    var v = 0 as i128
    for var i: usize = 0; i < s.size(); ++i {
        if s.data()[i] != ('-' as u8) {
            v = v * 10 + ((s.data()[i] - ('0' as u8)) as i128)
        }
    }

    return if (s.size() > 0 && s.data()[0] == ('-' as u8)) => (-v) else => v
}

/// One constant worked out in two number types: digits, or a fraction in
/// fold_float's form. `b` is "" where the second type has no such number.
struct Twin {
    var a: string
    var b: string
}

/// Whether a number of braces comes to the same in two fields: worked out in `was`
/// and converted to `want`, and worked out in `want`.
pub class FieldNumber {
    priv var _ctx:   *ASTContext
    priv var _d:     *Deduction?           ///< null for a constant, which has no typed operand.
    priv var _kind:  BuiltinKind
    priv var _bits:  usize
    priv var _exact: bool                  ///< a fraction that is rounded has no text.
    priv var _ce:    *ConstEval?   = null  ///< reads the names of constants.
    priv var _to:    *BuiltinType? = null  ///< the other type, for a number judged in both.
    priv var _one:   bool          = false ///< each number is a single one, which wraps.
    priv var _many:  *bool?        = null  ///< set where there are more than MOST_TEXTS results.

    fn FieldNumber(self,
                   ctx:   *ASTContext,
                   d:     *Deduction?,
                   kind:  BuiltinKind,
                   bits:  usize,
                   exact: bool) {
        self._ctx   = ctx
        self._d     = d
        self._kind  = kind
        self._bits  = bits
        self._exact = exact
    }

    /// The constant `e`, untyped literals and operators on them, worked out in the
    /// number type `k`: decimal digits, or a fraction as float_at gives it. "" for
    /// anything else, and where a step wraps, is not finite or does not fit.
    pub static fn constant(ctx: *ASTContext, e: *Expr?, k: BuiltinKind) -> string {
        if !is_constant(ctx, e) || !has_field_type(ctx, e) {
            return ""
        }

        var *i = builtin_info(k)
        var n  = FieldNumber(ctx, &null, k, i->bits, false)
        var s  = if (i->is_integer()) => (n._whole(e, true)) else => Span {}
        if s.known && (s.lo <= (i64::MIN as i128) || s.lo > (i64::MAX as i128)) {
            return ""
        }

        return n._text(e)
    }

    /// The text of the constant `e` that a cast to the type spelled `own` makes the
    /// right number where that is any of `kinds`, `e` worked out in it; "" for
    /// anything else, a number that one of them does not hold too.
    pub static fn in_each(ctx:         *ASTContext,
                          e:           *Expr?,
                          const kinds: [BuiltinKind],
                          const own:   string) -> string {
        var texts: [string]
        for var i: usize = 0; i < kinds.size(); ++i {
            var t = FieldNumber::constant(ctx, e, kinds[i])
            if t.size() == 0 {
                return ""
            }

            texts.push(t.copy())
        }

        // the number of one type is that of each other one, converted
        for var i: usize = 0; i < texts.size(); ++i {
            var ok = true
            for var j: usize = 0; ok && j < texts.size(); ++j {
                ok = if (builtin_info(kinds[j])->is_integer()) => (texts[i] == texts[j])
                     else => (!("0x" in texts[i])
                         || fold_float(
                             BuiltinKind::F64,
                             TokenKind::OpStar,
                             texts[i],
                             "1",
                             true,
                         ).size() > 0)
                         && float_at(kinds[j], texts[i]) == texts[j]
            }

            if ok {
                return texts[i].copy()
            }
        }

        // worked out in each type, it is another number: `0.1 * 3` in f32 and f64
        var out = ""
        for var i: usize = 0; i < texts.size(); ++i {
            if fold_float(
                BuiltinKind::F64,
                TokenKind::OpStar,
                texts[i],
                "1",
                true,
            ).size() == 0 {
                return ""
            }

            out += if (i + 1 == texts.size()) => (texts[i].copy())
                   else => f"__is_same({own}, {builtin_info(kinds[i])->cxx}) ? {texts[i]} : "
        }

        return out
    }

    /// The one value of `e` in `_kind`, as constant gives it.
    priv fn _text(self, e: *Expr?) -> string {
        if builtin_info(self._kind)->is_integer() {
            var s = self._whole(e, true)
            return if (s.known && s.lo == s.hi) => (digits(s.lo)) else => ""
        }

        var texts: [string]
        return if (self._texts(e, &texts)
                   && texts.size() == 1
                   && "0x" in texts[0]) => (texts[0].copy())
               else => ""
    }

    /// True as well for a value whose type is its own, for a pair of types the first
    /// of which is no number, and for a field that is no larger: its numbers are
    /// judged one by one. Sets `many` where it is false for the number of results.
    pub static fn same(ctx:  *ASTContext,
                       ce:   *ConstEval,
                       d:    *Deduction,
                       v:    *Expr,
                       was:  *Type?,
                       want: *Type,
                       at:   BracePart,
                       many: *bool) -> bool {
        var *t? = dyn_cast_if_present<StmtExpr>(given_value(v, false))
        if t != &null && t->tried != &null {
            return FieldNumber::same(ctx, ce, d, unwrap!(t->tried), was, want, at, many)
        }

        var *from? = number_type(was)
        var *to?   = number_type(want)
        if from == &null || to == &null {
            return true
        }

        // whole: `/` and the operators on bits mean the same in both
        var *i    = builtin_info(from->builtin)
        var *o    = builtin_info(to->builtin)
        var whole = i->is_integer() && o->is_integer()
        var part  = i->is_integer() && o->is_float()
        var real  = i->is_float() && o->is_float()
        if !part && !((whole || real) && to->size_bits > from->size_bits)
            || number_type(d->substitute(v->type_)) != from
            || !has_field_type(ctx, v) {
            return true
        }

        var n = FieldNumber(
            ctx,
            d,
            from->builtin,
            from->size_bits as usize,
            true,
        )

        n._ce   = ce
        n._to   = to
        n._many = many
        if real {
            var texts: [string]
            if n._texts(v, &texts) {
                return true
            }
        } else {
            // a float holds each whole number below the reach of its significand; f256
            // and f512 have no format and hold them all
            var bits = float_precision(&o->fp)
            var room = (1 as i128) << (if (bits > 0 && bits < 64) => (bits) else => 64)
            var s    = n._whole(v, whole)
            if s.known && (whole || s.lo >= -room && s.hi <= room) {
                return true
            }
        }

        if !is_constant(ctx, v, ce) {
            return false
        }

        // a nullable and a list of floats made from integers have no number of the
        // first type to take
        var ok = false
        n._chosen(v, &ok)
        return ok
            || !isa_and_present<NullableType>(canon_unqual(want))
                && (at == BracePart::Field || at == BracePart::Element && !part)
                && !calls_in_field_type(ctx, v)
    }

    /// The numbers of kind `k`, each a single one.
    priv fn _in(self, k: BuiltinKind, bits: usize) -> FieldNumber {
        var ok = false
        float_zero(k, &ok)
        var n = FieldNumber(
            self._ctx,
            self._d,
            k,
            bits,
            !ok && !builtin_info(k)->is_integer(),
        )

        n._ce   = self._ce
        n._many = self._many
        n._one  = true
        return n
    }

    /// The values the constant `e` has in `_kind` over the arms of its choices, not
    /// known where there are none or too many of them; `ok` where `_to` works each
    /// out to the same number. A fraction has no numbers in it, only `known`.
    priv fn _chosen(self, e: *Expr, ok: *bool) -> Span {
        var *to? = self._to
        *ok = false
        if to == &null || !is_constant(self._ctx, e, self._ce) {
            return Span {}
        }

        var from        = self._in(self._kind, self._bits)
        var into        = self._in(to->builtin, to->size_bits as usize)
        var all: [Twin]
        if !from._twins(&into, e, &all) {
            return Span {}
        }

        var out   = Span {}
        var whole = builtin_info(to->builtin)->is_integer()
        var known = builtin_info(self._kind)->is_integer()
        *ok = all.size() > 0
        for var i: usize = 0; i < all.size(); ++i {
            var v = if (known) => (number_at(all[i].a)) else => 0 as i128
            out = if (out.known) => (FieldNumber::_joined(out, span_of(v, v))) else => span_of(v, v)
            *ok = *ok
                && (if (whole) => (all[i].a == all[i].b)
                    else => all[i].b.size() > 0 && float_at(into._format(), all[i].a) == all[i].b)
        }

        return out
    }

    /// The numbers the constant `e` comes to over the arms of its choices, here and
    /// in `to`, into `out`: two of them that are the same pair once. False where one
    /// is none here, and for more than MOST_TEXTS.
    priv fn _twins(self, to: *FieldNumber, e: *Expr?, out: *[Twin]) -> bool {
        var *x? = given_value(e, false)
        if x == &null {
            return false
        }

        // one with a type of its own is worked out in that type and converted
        var own = !has_field_type(self._ctx, x)
        if own {
            var *t? = number_type(
                if (self._d != &null) => (self._d->substitute(x->type_)) else => x->type_,
            )

            if t == &null {
                return false
            }

            if t->builtin != self._kind || t->builtin != to->_kind {
                var n           = self._in(t->builtin, t->size_bits as usize)
                var all: [Twin]
                if !n._twins(&n, x, &all) {
                    return false
                }

                for var i: usize = 0; i < all.size(); ++i {
                    if !self._put(
                        out,
                        self._taken(all[i].a),
                        to->_taken(all[i].a),
                    ) {
                        return false
                    }
                }

                return true
            }
        }

        var a = ArgInfo()
        if literal_shape_of(self._ctx, unwrap!(x), &a) {
            return self._put(
                out,
                self._literal(unwrap!(x), &a),
                to->_literal(unwrap!(x), &a),
            )
        }

        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(x)
        if u != &null {
            var of: [Twin]
            if !self._twins(to, u->operand, &of) {
                return false
            }

            var k = u->op_token.kind
            for var i: usize = 0; i < of.size(); ++i {
                if !self._put(
                    out,
                    self._negated(k, of[i].a),
                    to->_negated(k, of[i].b),
                ) {
                    return false
                }
            }

            return true
        }

        var *b? = dyn_cast_if_present<BinaryOperatorExpr>(x)
        if b != &null {
            var ls:   [Twin]
            var rs:   [Twin]
            var k            = b->op_token.kind
            var count        = self._in(BuiltinKind::I64, 64)
            if !self._twins(to, b->lhs, &ls)
                || !(if (number_operator(k) >= 10) => (count._twins(
                         &count,
                         b->rhs,
                         &rs,
                     ))
                     else => self._twins(to, b->rhs, &rs)) {
                return false
            }

            for var i: usize = 0; i < ls.size(); ++i {
                for var j: usize = 0; j < rs.size(); ++j {
                    if !self._put(
                        out,
                        self._fold(k, ls[i].a, rs[j].a),
                        to->_fold(k, ls[i].b, rs[j].b),
                    ) {
                        return false
                    }
                }
            }

            return true
        }

        var arms: [*Expr?]
        if giving_arms_of(unwrap!(x), &arms) {
            for var i: usize = 0; i < arms.size(); ++i {
                if !self._twins(to, arms[i], out) {
                    return false
                }
            }

            return arms.size() > 0
        }

        var *t? = dyn_cast_if_present<StmtExpr>(x)
        if t != &null {
            return self._twins(to, t->tried, out)
        }

        if !own || self._ce == &null {
            return false
        }

        var c = self._ce->eval_int(x)
        var v = if (c.neg) => (-(c.mag as i128)) else => c.mag as i128
        var text = if (c.ok && !c.overflow && self._held(v, v).known) => (digits(v))
                   else => FieldNumber::constant(self._ctx, named_init(unwrap!(x)), self._kind)
        return self._put(out, text, text)
    }

    /// Adds a pair to `out` that is not in it. False for no number `a`, and for more
    /// than MOST_TEXTS pairs.
    priv fn _put(self, out: *[Twin], const a: string, const b: string) -> bool {
        if a.size() == 0 {
            return false
        }

        for var i: usize = 0; i < out->size(); ++i {
            if (*out)[i].a == a && (*out)[i].b == b {
                return true
            }
        }

        if out->size() == MOST_TEXTS {
            if self._many != &null {
                *unwrap!(self._many) = true
            }

            return false
        }

        out->push(Twin { a: a.copy(), b: b.copy() })
        return true
    }

    /// The constant `s` of another type converted to `_kind`; "" where that rounds a
    /// fraction to an infinity or does not hold the number.
    priv fn _taken(self, const s: string) -> string {
        if !builtin_info(self._kind)->is_integer() {
            return self._read(self._format(), s)
        }

        var v = if ("0x" in s) => (WHOLE_LIMIT) else => number_at(s)
        return if (self._held(v, v).known) => (s.copy()) else => ""
    }

    /// Unary operator `k` on the constant `s`, "" where it gives none.
    priv fn _negated(self, k: TokenKind, const s: string) -> string {
        var flip = k == TokenKind::OpTilde
        if s.size() == 0 || !flip && k != TokenKind::OpMinus {
            return ""
        }

        if !builtin_info(self._kind)->is_integer() {
            return fold_float(self._format(), k, s, "")
        }

        var v = if (flip) => (-number_at(s) - 1) else => -number_at(s)
        return FieldNumber::_digits_of(self._result(v, v))
    }

    /// Binary operator `k` on the constants `l` and `r`, "" where it gives no finite
    /// number.
    priv fn _fold(self, k: TokenKind, const l: string, const r: string) -> string {
        if l.size() == 0 || r.size() == 0 {
            return ""
        }

        if !builtin_info(self._kind)->is_integer() {
            var t = fold_float(self._format(), k, l, r, self._exact)
            return if ("0x" in t) => (t.copy()) else => ""
        }

        var a = number_at(l)
        var b = number_at(r)
        return FieldNumber::_digits_of(
            self._on(k, span_of(a, a), span_of(b, b), true),
        )
    }

    /// The digits of the one number in `s`.
    priv static fn _digits_of(s: Span) -> string {
        return if (s.known && s.lo == s.hi) => (digits(s.lo)) else => ""
    }

    /// The literal `x` of shape `a`: digits, or a fraction as _read gives it.
    priv fn _literal(self, x: *Expr, a: *ArgInfo) -> string {
        if builtin_info(self._kind)->is_integer() {
            return FieldNumber::_digits_of(self._literal_span(a))
        }

        var text = if (a->lit_text.size() == 0 && self._one) => (limit_text(x))
                   else => a->lit_text.copy()
        return if (text.size() == 0) => ("")
               else => self._read(
                   self._format(),
                   (if (a->lit_neg || isa<UnaryOperatorExpr>(x)) => ("-") else => "") + text,
               )
    }

    /// The integer literal of shape `a`.
    priv fn _literal_span(self, a: *ArgInfo) -> Span {
        if a->lit != LitKind::Int || a->lit_big || a->lit_hi >> 60 != 0 {
            return Span {}
        }

        var v = ((a->lit_hi as i128) << 64) + (a->lit_lo as i128)
        if a->lit_neg {
            v = -v
        }

        return self._held(v, v)
    }

    /// The format fractions are worked out in: f256 and f512 have none, and hold what
    /// an f128 holds.
    priv fn _format(self) -> BuiltinKind {
        var ok = false
        float_zero(self._kind, &ok)
        return if (ok) => (self._kind) else => BuiltinKind::F128
    }

    /// The step `e` that came to `s`: where that has no numbers, one of constants
    /// alone is worked out for each choice, for the numbers both types have.
    priv fn _settled(self, e: *Expr, s: Span) -> Span {
        if s.known || self._to == &null {
            return s
        }

        var ok = false
        var c  = self._chosen(e, &ok)
        return if (ok) => (c) else => Span {}
    }

    /// The values of `a` and of `b`.
    priv static fn _joined(a: Span, b: Span) -> Span {
        return span_of(
            if (a.lo < b.lo) => (a.lo) else => b.lo,
            if (a.hi > b.hi) => (a.hi) else => b.hi,
        )
    }

    /// The values of the integer `e`, none of whose steps wraps in `_kind`. `bits`:
    /// the other type is an integer too, so `/` and the operators on bits mean the
    /// same there.
    priv fn _whole(self, e: *Expr?, bits: bool) -> Span {
        var *x? = given_value(e, false)
        var a   = ArgInfo()
        if x == &null {
            return Span {}
        }

        if !has_field_type(self._ctx, x) {
            var *t? = if (self._d != &null) => (number_type(
                          self._d->substitute(x->type_),
                      ))
                      else => &null
            return if (t != &null) => (all_of(t->builtin, t->size_bits as usize)) else => Span {}
        }

        if literal_shape_of(self._ctx, unwrap!(x), &a) {
            return self._literal_span(&a)
        }

        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(x)
        if u != &null {
            var s    = self._whole(u->operand, bits)
            var flip = u->op_token.kind == TokenKind::OpTilde
            var out  = Span {}
            if s.known && !flip {
                out = self._held(-s.hi, -s.lo)
            } else if s.known && bits && builtin_info(self._kind)->is_signed() {
                out = span_of(-s.hi - 1, -s.lo - 1)
            }

            return self._settled(unwrap!(x), out)
        }

        var *b? = dyn_cast_if_present<BinaryOperatorExpr>(x)
        if b != &null {
            return self._settled(unwrap!(x), self._step(unwrap!(b), bits))
        }

        var arms: [*Expr?]
        if giving_arms_of(unwrap!(x), &arms) {
            var out = Span {}
            for var i: usize = 0; i < arms.size(); ++i {
                var s = self._whole(arms[i], bits)
                if !s.known {
                    return s
                }

                out = if (out.known) => (FieldNumber::_joined(out, s)) else => s
            }

            return out
        }

        var *t? = dyn_cast_if_present<StmtExpr>(x)
        return if (t != &null) => (self._whole(t->tried, bits)) else => Span {}
    }

    /// The operator `b` on the values of its operands.
    priv fn _step(self, b: *BinaryOperatorExpr, bits: bool) -> Span {
        var k = b->op_token.kind
        var l = self._whole(b->lhs, bits)
        if !l.known {
            return l
        }

        var shift = number_operator(k) >= 10
        var r = if (shift && !bits) => (Span {}) else => self._whole(b->rhs, bits)
        return if (!r.known) => (r) else => self._on(k, l, r, bits)
    }

    /// Operator `k` on the values `l` and `r`.
    priv fn _on(self, k: TokenKind, l: Span, r: Span, bits: bool) -> Span {
        if number_operator(k) >= 10 {
            // a count is read modulo the register width, another one in each type
            var wide = (if (self._bits > 64) => 128
                        else => if (self._bits > 32) => 64 else => 32) as i128
            var by = if (self._one) => ((r.lo % wide + wide) % wide) else => r.lo
            if r.lo != r.hi || by < 0 || !self._one && by >= (self._bits as i128) {
                return Span {}
            }

            if k == TokenKind::OpGreaterGreater {
                return span_of(l.lo >> by, l.hi >> by)
            }

            if by > 124 {
                return Span {}
            }

            var times = (1 as i128) << by
            return self._result(product(l.lo, times), product(l.hi, times))
        }

        if k == TokenKind::OpPlus {
            return self._result(l.lo + r.lo, l.hi + r.hi)
        }

        if k == TokenKind::OpMinus {
            return self._result(l.lo - r.hi, l.hi - r.lo)
        }

        // the corners hold the least and the largest of a product, and of a
        // quotient by a divisor of one sign
        var at: [i128] = [
            product(l.lo, r.lo),
            product(l.lo, r.hi),
            product(l.hi, r.lo),
            product(l.hi, r.hi),
        ]

        if k != TokenKind::OpStar {
            if !bits {
                return Span {}
            }

            if l.lo == l.hi
                && r.lo == r.hi
                && k != TokenKind::OpSlash
                && (k != TokenKind::OpPercent || r.lo != 0) {
                var v =      if (k == TokenKind::OpAmp) => (l.lo & r.lo)
                        else if (k == TokenKind::OpPipe) => (l.lo | r.lo)
                        else if (k == TokenKind::OpCaret) => (l.lo ^ r.lo)
                        else => l.lo % r.lo
                return self._result(v, v)
            }

            if k == TokenKind::OpAmp || k == TokenKind::OpPipe || k == TokenKind::OpCaret {
                // no result has a bit above the highest of its operands
                return all_of(self._kind, self._bits)
            }

            // a divisor of 0 ends the program in both types
            if r.lo == 0 && r.hi == 0 {
                return Span {}
            }

            if k == TokenKind::OpPercent {
                var most = (if (-r.lo > r.hi) => (-r.lo) else => r.hi) - 1
                return span_of(
                    if (l.lo < 0) => (-most) else => 0,
                    if (l.hi > 0) => (most) else => 0,
                )
            }

            // around 0 the divisors next to it give the largest quotients
            if r.lo <= 0 && r.hi >= 0 {
                var a = (if (r.lo < 0) => -1 else => 1) as i128
                var b = (if (r.hi > 0) => 1 else => -1) as i128
                at = [0 as i128, l.lo * a, l.lo * b, l.hi * a, l.hi * b]
            } else {
                at = [l.lo / r.lo, l.lo / r.hi, l.hi / r.lo, l.hi / r.hi]
            }
        }

        var lo = at[0]
        var hi = at[0]
        for v in at {
            lo = if (v < lo) => (v) else => lo
            hi = if (v > hi) => (v) else => hi
        }

        return self._result(lo, hi)
    }

    /// The numbers from `lo` to `hi` where `_kind` has all of them.
    priv fn _held(self, lo: i128, hi: i128) -> Span {
        var s = all_of(self._kind, self._bits)
        return if (s.known && s.lo <= lo && hi <= s.hi) => (span_of(lo, hi)) else => Span {}
    }

    /// The numbers from `lo` to `hi` as a step comes to them: a single one wraps.
    priv fn _result(self, lo: i128, hi: i128) -> Span {
        var s   = self._held(lo, hi)
        var all = all_of(self._kind, self._bits)
        if s.known
            || !self._one
            || !all.known
            || self._bits > 64
            || lo != hi
            || lo >= WHOLE_LIMIT
            || lo <= -WHOLE_LIMIT {
            return s
        }

        var size = (1 as i128) << self._bits
        var v    = ((lo - all.lo) % size + size) % size + all.lo
        return span_of(v, v)
    }

    /// The values of the fraction `e` into `out`, in fold_float's form. False where a
    /// step of it is rounded in `_kind`, or can be, and `_exact` asks for none.
    priv fn _texts(self, e: *Expr?, out: *[string]) -> bool {
        var *x? = given_value(e, false)
        var a   = ArgInfo()
        if x == &null {
            return false
        }

        if !has_field_type(self._ctx, x) {
            return false
        }

        if literal_shape_of(self._ctx, unwrap!(x), &a) {
            out->push(self._literal(unwrap!(x), &a))
            return (*out)[out->size() - 1].size() != 0
        }

        var fk  = self._format()
        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(x)
        if u != &null {
            var of: [string]
            if u->op_token.kind != TokenKind::OpMinus || !self._texts(u->operand, &of) {
                return false
            }

            for var i: usize = 0; i < of.size(); ++i {
                out->push(fold_float(fk, TokenKind::OpMinus, of[i], ""))
            }

            return true
        }

        var *b? = dyn_cast_if_present<BinaryOperatorExpr>(x)
        if b != &null {
            var ls: [string]
            var rs: [string]
            if !self._texts(b->lhs, &ls)
                || !self._texts(b->rhs, &rs)
                || out->size() + ls.size() * rs.size() > MOST_TEXTS {
                return false
            }

            for var i: usize = 0; i < ls.size(); ++i {
                for var j: usize = 0; j < rs.size(); ++j {
                    var text = fold_float(
                        fk,
                        b->op_token.kind,
                        ls[i],
                        rs[j],
                        self._exact,
                    )

                    if text.size() == 0 {
                        return false
                    }

                    out->push(text.copy())
                }
            }

            return true
        }

        var arms: [*Expr?]
        if giving_arms_of(unwrap!(x), &arms) {
            for var i: usize = 0; i < arms.size(); ++i {
                if !self._texts(arms[i], out) {
                    return false
                }
            }

            return true
        }

        var *t? = dyn_cast_if_present<StmtExpr>(x)
        return t != &null && self._texts(t->tried, out)
    }

    /// Number text `read` as float `k`; "" where `_exact` and it is rounded.
    priv fn _read(self, k: BuiltinKind, const read: string) -> string {
        return if (self._exact) => (fold_float(
                   k,
                   TokenKind::OpStar,
                   read,
                   "1",
                   true,
               ))
               else => float_at(k, read)
    }
}
