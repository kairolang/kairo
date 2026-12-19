/// --- The Kairo Project ------------------------ Codegen/Emit/Lanes.k --- ///
///
/// Lane vector and mask expressions, as the backend takes them.
///
///   \detail
///     A lane vector is the backend's GNU vector of its shape and a mask a
///     record holding the signed integer vector of its width
///     (Speller::lane_spelling). Everything Sema decided is spelled here:
///     the backend chooses no operator, conversion or shift count rule.
///
///       a + b (lanes)       (a + b)
///       a < b               ::__kairo_lm<T, B>{ (::__kairo_lv<T, B>)(a < b) }
///       m & n, m == n       ::__kairo_lm<T, B>{ (m).v & (n).v }, { ~((m).v ^ (n).v) }
///       v << n, v >> c      ::__kairo_lsh(v, n, op), ::__kairo_lshv(v, (V)(c), op)
///       v[i], m[i]          (v)[::__kairo_ix(i, N)], ((m).v[...] != 0)
///       x as U              __builtin_convertvector, ::__kairo_lfi for float to integer
///       [a, b, c, d]        V{a, b, c, d}; a mask's lanes as 0 / -1
///
///     A lane of a vector is no object C++ can bind a reference to, so a
///     write through one that the scalar forms would bind (a wrapping
///     `v[i] += 1`, any write to a mask lane) binds the vector and the
///     index instead, as a bit-field's object is bound (_bitfield_form).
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
ffi "c++" import "Native/Shims.hh"
ffi "c++" import "clang/Basic/TokenKinds.h"
ffi "c++" import "vector"

import AST::ASTSupport::FrozenList
import AST::ExprFacts::{
    bitcast_callee,
    checked_lane_index,
    lane_query_of,
    lane_query_value,
    strip_parens,
}
import AST::LangItems::LowerTargets
import AST::Node::Base::{
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinType,
    LaneVectorType,
    builtin_info,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    InitListExpr,
    LANE_PATH_FMA,
    LANE_PATH_MINMAX,
    LANE_PATH_PSHUFB,
    LANE_PATH_SCALAR,
    LANE_PATH_SQRT,
    LANE_PATH_SWIZZLE,
    LANE_PATH_TBL,
    ListLiteralExpr,
    ParenExpr,
    SubscriptExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::OperatorFacts::OperatorFacts
import AST::VisibilityFacts::decl_in_library
import Codegen::Emit::Convert
import Codegen::Emit::Decls
import Codegen::Emit::EmitIR::EmitIR
import Codegen::Emit::Exprs
import Codegen::Emit::Forms
import Codegen::Emit::Stmts
import Codegen::Spell::Spell::Speller
import Location::SourceRange::SourceRange
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

extend EmitIR {
    /// `t` (through a reference, any cv) as a lane vector or mask, or null.
    prot fn _lane(self, t: *Type?) -> *LaneVectorType? {
        return dyn_cast_if_present<LaneVectorType>(Speller::strip_ref(t))
    }

    priv fn _lane_op_text(self, k: TokenKind) -> string {
        return OperatorFacts::cxx_symbol(k)
    }

    /// The routines' code of a comparison (`==` 0, `!=` 1, `<` 2, `<=` 3,
    /// `>` 4, `>=` 5), for vcmp; -1 for any other operator.
    priv fn _eval_cmp(self, k: TokenKind) -> i32 {
        if k == TokenKind::OpEqualEqual {
            return 0
        }

        if k == TokenKind::OpExclaimEqual || k == TokenKind::KwNotEq {
            return 1
        }

        if k == TokenKind::OpLess {
            return 2
        }

        if k == TokenKind::OpLessEqual {
            return 3
        }

        if k == TokenKind::OpGreater {
            return 4
        }

        if k == TokenKind::OpGreaterEqual {
            return 5
        }

        return -1
    }

    /// A lane operator on `v` in an eval context is spelled through vop:
    /// float lanes (the routines) and signed integer lanes (wrapping).
    prot fn _eval_lanes(self, v: *LaneVectorType) -> bool {
        return (v->is_float_lanes() || v->is_signed_lanes()) && self._in_eval()
    }

    /// `::__kairo_l<form><<code>>(` a `, ` b `)`: an eval form of two
    /// operands, and the run-time form too where `scalar` (lane_scalar):
    /// `<code, 2>`, the `f32` lanes' path per lane on the scalar unit
    /// (_path_arg's layout).
    priv fn _eval_call(self,
                       at:         SourceRange,
                       const form: string,
                       code:       i32,
                       scalar:     bool,
                       a:          fn(),
                       b:          fn()) {
        var *s = self._cg->out()
        var p  = if (scalar) => (", 2") else => ""
        s->spell(at, "::" + LowerTargets::lane_helper(form) + f"<{code}{p}>(")
        a()
        s->spell(at, ", ")
        b()
        s->spell(at, ")")
    }

    /// `l OP r` with a lane operand on the left (the right one for a
    /// scalar shift count is a scalar). False: not a lane operator.
    prot fn _lane_binary(self, n: *BinaryOperatorExpr) -> bool {
        var *v? = self._lane(n->lhs->type_)
        if v == &null {
            return false
        }

        var at  = n->range
        var *s  = self._cg->out()
        var k   = n->op_token.kind
        var sym = self._lane_op_text(k)
        if k == TokenKind::OpLessLess || k == TokenKind::OpGreaterGreater {
            var dir = if (k == TokenKind::OpLessLess) => ("0") else => "1"
            if self._lane(n->rhs->type_) != &null {
                s->spell(at, "::" + LowerTargets::lane_helper("shv") + "(")
                self.emit(n->lhs)
                s->spell(at, ", (" + Speller::lane_spelling(unwrap!(v), false) + ")(")
                self.emit(n->rhs)
                s->spell(at, "), " + dir + ").v")
            } else {
                s->spell(at, "::" + LowerTargets::lane_helper("sh") + "(")
                self.emit(n->lhs)
                s->spell(at, ", ")
                self.emit(n->rhs)
                s->spell(at, ", " + dir + ").v")
            }

            return true
        }

        var cmp = k == TokenKind::OpEqualEqual
            || k == TokenKind::OpExclaimEqual
            || k == TokenKind::KwNotEq
            || k == TokenKind::OpLess
            || k == TokenKind::OpLessEqual
            || k == TokenKind::OpGreater
            || k == TokenKind::OpGreaterEqual
        if v->is_mask {
            // On the stored vectors: `==` is ~(a ^ b), `!=` is a ^ b.
            var ms = Speller::lane_spelling(unwrap!(v), false)
            s->spell(at, ms + "{")
            if k == TokenKind::OpEqualEqual {
                s->spell(at, "~(")
            }

            s->spell(at, "(")
            self.emit(n->lhs)
            s->spell(at, ").v " + (if (cmp) => ("^") else => sym) + " (")
            self.emit(n->rhs)
            s->spell(at, ").v")
            if k == TokenKind::OpEqualEqual {
                s->spell(at, ")")
            }

            s->spell(at, "}")
            return true
        }

        if cmp {
            // The backend's comparison is the mask's stored vector (lanes 0
            // and -1 of the operands' width); a float `!=` is the unordered
            // form, true on a NaN lane.
            var *m? = self._lane(n->type_)
            if m == &null {
                self._ice(
                    at,
                    "EmitIR: a lane comparison not typed as a mask; OperatorTyping invariant",
                )

                return true
            }

            s->spell(
                at,
                Speller::lane_spelling(unwrap!(m), false) + "{(" + Speller::lane_spelling(unwrap!(m), true) + ")(",
            )

            if v->is_float_lanes() && (self._in_eval() || n->lane_scalar) {
                self._eval_call(
                    at,
                    "vcmp",
                    self._eval_cmp(k),
                    n->lane_scalar,
                    fn () { self.emit(n->lhs) },
                    fn () { self.emit(n->rhs) },
                )
            } else {
                self.emit(n->lhs)
                s->spell(at, " " + sym + " ")
                self.emit(n->rhs)
            }

            s->spell(at, ")}")
            return true
        }

        // A float lane operator in an eval context: lane by lane on the
        // routines, so no lane is refused for its value; a signed
        // lane's `+ - *` wraps there as at run time. Per lane on the
        // scalar unit (lane_scalar), the run-time form is lane by lane too.
        var eop = Speller::eval_op(k)
        if eop >= 0 && (self._eval_lanes(unwrap!(v)) || n->lane_scalar) {
            self._eval_call(
                at,
                "vop",
                eop,
                n->lane_scalar,
                fn () { self.emit(n->lhs) },
                fn () { self.emit(n->rhs) },
            )

            s->spell(at, ".v")
            return true
        }

        // `+ - * / & | ^`: the backend's vector operator. An integer lane
        // wraps (a vector operation carries no no-overflow flag).
        s->spell(at, "(")
        self.emit(n->lhs)
        s->spell(at, " " + sym + " ")
        self.emit(n->rhs)
        s->spell(at, ")")
        return true
    }

    /// `-v`, `+v`, `~v`, `~m`. False: not a lane operand.
    prot fn _lane_unary(self, n: *UnaryOperatorExpr) -> bool {
        var *v? = self._lane(n->operand->type_)
        var k   = n->op_token.kind
        if v == &null || !n->is_prefix() || k == TokenKind::OpAmp || k == TokenKind::OpStar {
            return false
        }

        var *s = self._cg->out()
        if v->is_mask {
            s->spell(n->range, Speller::lane_spelling(unwrap!(v), false) + "{~(")
            self.emit(n->operand)
            s->spell(n->range, ").v}")
            return true
        }

        // `-v` on signed lanes in an eval context: 0 - v, wrapping.
        if k == TokenKind::OpMinus && v->is_signed_lanes() && self._in_eval() {
            s->spell(
                n->range,
                "::" + LowerTargets::lane_helper("vop") + "<1>(" + Speller::lane_spelling(unwrap!(v), false) + "{}, ",
            )

            self.emit(n->operand)
            s->spell(n->range, ").v")
            return true
        }

        s->spell(n->range, "(")
        s->create(n->op_token)
        s->spell(n->range, "(")
        self.emit(n->operand)
        s->spell(n->range, "))")
        return true
    }

    /// The index of lane access `n` on `v`: checked unless proven in range.
    priv fn _lane_index(self, n: *SubscriptExpr, v: *LaneVectorType) {
        var *s = self._cg->out()
        if checked_lane_index(n) == &null {
            self.emit(n->index)
            return
        }

        s->spell(n->range, "::" + LowerTargets::index_check() + "(")
        self.emit(n->index)
        s->spell(n->range, f", {v->lanes})")
    }

    /// `v[i]` read or written; a mask lane read as `bool`. False: not a lane
    /// access.
    prot fn _lane_subscript(self, n: *SubscriptExpr) -> bool {
        var *v? = self._lane(n->base->type_)
        if v == &null {
            return false
        }

        var *s = self._cg->out()
        if v->is_mask {
            s->spell(n->range, "(((")
            self.emit(n->base)
            s->spell(n->range, ").v[")
            self._lane_index(n, unwrap!(v))
            s->spell(n->range, "]) != 0)")
            return true
        }

        s->spell(n->range, "(")
        self.emit(n->base)
        s->spell(n->range, ")[")
        self._lane_index(n, unwrap!(v))
        s->spell(n->range, "]")
        return true
    }

    /// `[a, b, c, d]` as a lane vector or mask. False: another init list.
    prot fn _lane_init_list(self, n: *InitListExpr) -> bool {
        var *v? = self._lane(n->type_)
        if v == &null {
            return false
        }

        var *s = self._cg->out()
        if v->is_mask {
            var lane = builtin_info(v->lane)->cxx.copy()
            s->spell(
                n->range,
                Speller::lane_spelling(unwrap!(v), false) + "{" + Speller::lane_spelling(unwrap!(v), true) + "{",
            )

            for var i: usize = 0; i < n->elements.size(); ++i {
                if i > 0 {
                    s->spell(n->range, ", ")
                }

                s->spell(n->range, "static_cast<" + lane + ">((")
                self.emit(n->elements[i])
                s->spell(n->range, ") ? -1 : 0)")
            }

            s->spell(n->range, "}}")
            return true
        }

        s->spell(n->range, Speller::lane_spelling(unwrap!(v), false) + "{")
        for var i: usize = 0; i < n->elements.size(); ++i {
            if i > 0 {
                s->spell(n->range, ", ")
            }

            // Each element converts to the lane type explicitly: the braces
            // would refuse a narrowing the lane rules accepted (an `i8`
            // into `i32` lanes is fine, a literal typed as the lane too).
            s->spell(
                n->range,
                "static_cast<" + builtin_info(v->lane)->cxx + ">(",
            )

            self.emit(n->elements[i])
            s->spell(n->range, ")")
        }

        s->spell(n->range, "}")
        return true
    }

    /// `x as U` with a lane type on either side (CastTyping).
    /// False: not a lane conversion.
    prot fn _lane_cast(self, n: *TypeCastExpr) -> bool {
        if is_null_addr(n->target) || n->target->canonical == &null {
            return false
        }

        var *to? = self._lane(n->target->canonical)
        var *fr? = self._lane(n->operand->type_)
        if to == &null || fr == &null {
            return false
        }

        var *s = self._cg->out()
        var at = n->range
        if to == fr {
            self.emit(n->operand)
            return true
        }

        var ts = Speller::lane_spelling(unwrap!(to), false)
        var ti = Speller::lane_spelling(unwrap!(to), true)
        if fr->is_mask && to->is_mask {
            s->spell(at, ts + "{__builtin_convertvector((")
            self.emit(n->operand)
            s->spell(at, ").v, " + ti + ")}")
            return true
        }

        if fr->is_mask {
            // The stored lanes are 0 and -1: extended by their sign, all ones
            // at any width.
            s->spell(at, "__builtin_convertvector((")
            self.emit(n->operand)
            s->spell(at, ").v, " + ts + ")")
            return true
        }

        if to->is_mask {
            s->spell(at, ts + "{__builtin_convertvector(((")
            self.emit(n->operand)
            s->spell(at, ") != 0), " + ti + ")}")
            return true
        }

        // In an eval context every conversion with a float side runs the
        // routines lane by lane.
        if (fr->is_float_lanes() || to->is_float_lanes()) && self._in_eval() {
            s->spell(
                at,
                "::" + LowerTargets::lane_helper("vcv") + "<" + ts + ">(",
            )

            self.emit(n->operand)
            s->spell(at, ").v")
            return true
        }

        if fr->is_float_lanes() && to->is_int_lanes() {
            s->spell(
                at,
                "::" + LowerTargets::lane_helper("fi") + "<" + ts + ">(",
            )

            self.emit(n->operand)
            s->spell(at, ").v")
            return true
        }

        s->spell(at, "__builtin_convertvector(")
        self.emit(n->operand)
        s->spell(at, ", " + ts + ")")
        return true
    }

    /// The lane access `e` is (parens aside), or null.
    prot fn _lane_place(self, e: *Expr?) -> *SubscriptExpr? {
        var *x? = e
        while x != &null && isa<ParenExpr>(x) {
            x = cast<ParenExpr>(x)->inner
        }

        var *sub? = dyn_cast_if_present<SubscriptExpr>(x)
        if sub == &null || is_null_addr(sub->base) || self._lane(sub->base->type_) == &null {
            return &null
        }

        return sub
    }

    /// A write to one lane that cannot go through a reference to it: the
    /// vector and the index are bound once, then
    /// `o[i] = <value>` (`o.v[i] = (<value>) ? -1 : 0` on a mask), where
    /// `value` is emitted by `val` reading the old lane with `old`. The new
    /// lane is the value, or the old one when `postfix_old`.
    prot fn _lane_write_form(self,
                             n:           *Expr,
                             place:       *SubscriptExpr,
                             val:         fn(fn()),
                             postfix_old: bool) {
        var *v = unwrap!(self._lane(place->base->type_))
        var at = n->range
        var *s = self._cg->out()
        var d  = self._bind_depth
        self._bind_depth += 1
        var o   = LowerTargets::wrap_tmp("p", d)
        var ix  = LowerTargets::wrap_tmp("i", d)
        var old = LowerTargets::wrap_tmp("o", d)
        var lane = if (v->is_mask) => (o.copy() + ".v[" + ix + "]")
                   else => (o.copy() + "[" + ix + "]")
        var read = if (v->is_mask) => ("(" + lane + " != 0)") else => lane.copy()
        var *pr  = &read
        var stmt = self._stmt_node == n
        self._form_open(at)
        s->spell(at, "auto&& " + o + " = (")
        self.emit(place->base)
        s->spell(at, "); auto " + ix + " = ")
        self._lane_index(place, v)
        s->spell(at, "; ")
        if postfix_old && !stmt {
            s->spell(at, "auto " + old + " = " + read + "; ")
        }

        s->spell(at, lane.copy() + " = ")
        if v->is_mask {
            s->spell(at, "static_cast<" + builtin_info(v->lane)->cxx + ">((")
        }

        val(fn () { s->spell(at, *pr) })
        if v->is_mask {
            s->spell(at, ") ? -1 : 0)")
        }

        s->spell(at, ";")
        if !stmt {
            s->spell(at, " ")
            self._form_value(at)
            s->spell(at, (if (postfix_old) => (old) else => read) + ";")
        }

        self._form_close(at)
        self._bind_depth = d
    }

    /// `v op= w` and `v[i] op= x` on lanes. False: not a lane assignment.
    prot fn _lane_assign(self, n: *AssignOperatorExpr) -> bool {
        var k    = n->op_token.kind
        var *pl? = self._lane_place(n->lhs)
        if pl != &null {
            var *pv  = unwrap!(self._lane(pl->base->type_))
            var *t?  = n->lhs->type_
            var base = OperatorFacts::compound_base(k)
            var ints = pv->is_int_lanes()
                && (base == TokenKind::OpPlus
                    || base == TokenKind::OpMinus
                    || base == TokenKind::OpStar
                    || base == TokenKind::OpLessLess
                    || base == TokenKind::OpGreaterGreater)
            // A float or bitwise lane op= is the backend's own on the lane
            // lvalue; only the wrapping forms and the mask lanes bind it,
            // and a float one in an eval context, which runs the routines.
            var eop = Speller::eval_op(base)
            var evf = eop >= 0 && pv->is_float_lanes() && self._in_eval()
            if k != TokenKind::OpEqual && !pv->is_mask && !ints && !evf {
                return false
            }

            if k == TokenKind::OpEqual && !pv->is_mask {
                return false
            }

            self._lane_write_form(
                n,
                unwrap!(pl),
                fn (old: fn()) {
                    if k == TokenKind::OpEqual {
                        self._value(n->rhs, t)
                    } else if pv->is_mask {
                        self._cg->out()->spell(n->range, "(")
                        old()
                        self._cg->out()->spell(n->range, " " + OperatorFacts::cxx_symbol(base) + " (")
                        self._value(n->rhs, t)
                        self._cg->out()->spell(n->range, "))")
                    } else if evf {
                        // the lane read is no object a reference binds: a copy
                        self._eval_call(
                            n->range,
                            "fop",
                            eop,
                            false,
                            fn () {
                                self._cg->out()->spell(n->range, "static_cast<" + builtin_info(pv->lane)->cxx + ">(")
                                old()
                                self._cg->out()->spell(n->range, ")")
                            },
                            fn () { self._value(n->rhs, t) },
                        )
                    } else if base == TokenKind::OpLessLess || base == TokenKind::OpGreaterGreater {
                        self._shift_form(n->range, base, old, fn () { self.emit(n->rhs) }, t, false)
                    } else {
                        self._op_form(n->range, base, old, fn () { self._value(n->rhs, t) }, t)
                    }
                },
                false,
            )

            return true
        }

        var *v? = self._lane(n->lhs->type_)
        if v == &null || k == TokenKind::OpEqual {
            return false
        }

        var base = OperatorFacts::compound_base(k)
        var mask = v->is_mask
        var sh   = base == TokenKind::OpLessLess || base == TokenKind::OpGreaterGreater
        var vop  = Speller::eval_op(base)
        if vop >= 0 && (self._eval_lanes(unwrap!(v)) || n->lane_scalar) {
            self._cg->out()->spell(n->range, "(")
            self._eval_call(
                n->range,
                "vopa",
                vop,
                n->lane_scalar,
                fn () { self.emit(n->lhs) },
                fn () { self.emit(n->rhs) },
            )

            self._cg->out()->spell(n->range, ")")
            return true
        }

        if !mask && !sh {
            // `+= -= *= /= &= |= ^=`: the backend's own on the vector.
            var *s = self._cg->out()
            s->spell(n->range, "(")
            self.emit(n->lhs)
            s->create(n->op_token)
            self.emit(n->rhs)
            s->spell(n->range, ")")
            return true
        }

        var at = n->range
        var *s = self._cg->out()
        var d  = self._bind_depth
        self._bind_depth += 1
        var p = LowerTargets::wrap_tmp("p", d)
        self._form_open(at)
        s->spell(at, "auto& " + p + " = (")
        self.emit(n->lhs)
        s->spell(at, "); ")
        if mask {
            s->spell(at, p.copy() + ".v " + OperatorFacts::cxx_symbol(k) + " (")
            self.emit(n->rhs)
            s->spell(at, ").v;")
        } else {
            var dir = if (base == TokenKind::OpLessLess) => ("0") else => "1"
            var form = if (self._lane(n->rhs->type_) != &null) => ("shv") else => "sh"
            s->spell(
                at,
                p.copy() + " = ::" + LowerTargets::lane_helper(form) + "(" + p + ", ",
            )

            if form == "shv" {
                s->spell(at, "(" + Speller::lane_spelling(unwrap!(v), false) + ")(")
                self.emit(n->rhs)
                s->spell(at, ")")
            } else {
                self.emit(n->rhs)
            }

            s->spell(at, ", " + dir + ").v;")
        }

        if self._stmt_node != n {
            s->spell(at, " ")
            self._form_value(at)
            s->spell(at, p.copy() + ";")
        }

        self._form_close(at)
        self._bind_depth = d
        return true
    }

    /// `v[i]++`, `--m`... on a lane that wraps: bound as _lane_write_form
    /// binds it. False: not a lane place, or a float lane the backend steps
    /// in place.
    prot fn _lane_incdec(self, n: *UnaryOperatorExpr) -> bool {
        var *pl? = self._lane_place(n->operand)
        if pl == &null || !unwrap!(self._lane(pl->base->type_))->is_int_lanes() {
            return false
        }

        var k = if (n->op_token.kind == TokenKind::OpPlusPlus) => (TokenKind::OpPlus)
                else => TokenKind::OpMinus
        var *t? = n->operand->type_
        self._lane_write_form(
            n,
            unwrap!(pl),
            fn (old: fn()) {
                self._op_form(n->range, k, old, fn () { self._cg->out()->spell(n->range, "1") }, t)
            },
            n->is_postfix(),
        )

        return true
    }

    /// `__builtin_simd_<form>(...)` (CallTyping::_lane_form). False: not a
    /// lane form.
    prot fn _lane_form_call(self, n: *CallExpr) -> bool {
        // `__builtin_bitcast` in an eval context, any type: the backend's own
        // bit cast, which it evaluates; the library's function is no constant
        // expression.
        var *bc? = bitcast_callee(n)
        if bc != &null && decl_in_library(bc) && self._in_eval() {
            var *s = self._cg->out()
            // a wide float class and its encoding: the class's own field,
            // since the backend's evaluator cannot bit cast a _BitInt
            if self._wide_float(n->args[0]->type_) && !self._wide_float(n->type_) {
                s->spell(
                    n->range,
                    "static_cast<" + self._spell._type(n->type_) + ">((",
                )

                self.emit(n->args[0])
                s->spell(n->range, ").bits)")
                return true
            }

            if self._wide_float(n->type_) && !self._wide_float(n->args[0]->type_) {
                s->spell(
                    n->range,
                    self._spell.qualifier(canon_unqual(n->type_)) + "::from_bits(",
                )

                self.emit(n->args[0])
                s->spell(n->range, ")")
                return true
            }

            s->spell(
                n->range,
                LowerTargets::clang_bit_cast() + "(" + self._spell._type(
                    n->type_,
                ) + ", (",
            )

            self.emit(n->args[0])
            s->spell(n->range, "))")
            return true
        }

        var *id? = dyn_cast_if_present<NamedIdentExpr>(self._strip(n->callee))
        if id == &null || id->is_bound() {
            return false
        }

        var name = self._cg->ctx->get_spelling(id->name)
        if !name.starts_with("__builtin_simd_") {
            return false
        }

        var *s = self._cg->out()
        var at = n->range
        if name == "__builtin_simd_splat" {
            var *v? = self._lane(n->type_)
            if v == &null {
                self._ice(
                    at,
                    "EmitIR: a splat not typed as a lane vector; CallTyping invariant",
                )

                return true
            }

            var lane = builtin_info(v->lane)->cxx.copy()
            if v->is_mask {
                s->spell(
                    at,
                    Speller::lane_spelling(unwrap!(v), false) + "{::" + LowerTargets::lane_helper("splat") + "<" + Speller::lane_spelling(unwrap!(v), true) + ">(static_cast<" + lane + ">((",
                )

                self.emit(n->args[0])
                s->spell(at, ") ? -1 : 0)).v}")
                return true
            }

            s->spell(
                at,
                "::" + LowerTargets::lane_helper("splat") + "<" + Speller::lane_spelling(unwrap!(v), false) + ">(static_cast<" + lane + ">(",
            )

            self.emit(n->args[0])
            s->spell(at, ")).v")
            return true
        }

        var form = name[15..].copy()
        if form == "is_vector" || form == "is_mask" || form == "lane_count" {
            self._lane_query(n, form)
            return true
        }

        if form == "shuffle" {
            self._lane_shuffle(n)
            return true
        }

        // The forms that have an instruction path pick it by a template
        // argument, LaneLevelCheck's verdict for the enclosing function:
        // per float width (_path_arg), since a type parameter's instance
        // picks its own.
        var p      = n->lane_path | n->lane_path_f64
        var helper = form.copy()
        var targs  = ""
        var ret    = true
        if form == "select" {
            helper = "sel"
        } else if form == "bitmask" {
            helper = "bits"
            ret    = false
        } else if form == "any" || form == "all" {
            ret = false
        } else if form == "min" || form == "max" {
            targs = f"<{_path_arg(n, LANE_PATH_MINMAX)}>"
        } else if form == "sqrt" {
            targs = f"<{_path_arg(n, LANE_PATH_SQRT)}>"
        } else if form == "fma" {
            targs = f"<{_path_arg(n, LANE_PATH_FMA)}>"
        } else if form == "lookup" {
            if (p & LANE_PATH_PSHUFB) != 0 {
                helper = "pshufb"
            } else if (p & LANE_PATH_TBL) != 0 {
                helper = "tbl"
            } else if (p & LANE_PATH_SWIZZLE) != 0 {
                helper = "swizzle"
            }
        } else if form.starts_with("reduce_") {
            // add and mul take the scalar unit's path, min and max theirs
            var ro   = _reduce_op(form[7..].copy())
            var flag = if (ro <= 1) => (LANE_PATH_SCALAR) else => LANE_PATH_MINMAX
            helper = "red"
            targs  = f"<{ro}, {_path_arg(n, flag)}>"
            ret    = false
        }

        s->spell(at, "::" + LowerTargets::lane_helper(helper) + targs + "(")
        for var i: usize = 0; i < n->args.size(); ++i {
            if i > 0 {
                s->spell(at, ", ")
            }

            self.emit(n->args[i])
        }

        // A helper that returns a lane vector returns it in the helper
        // record (lane_ret).
        s->spell(at, if (ret) => (").v") else => ")")
        return true
    }

    /// A lane query: the value Sema knows for a concrete type, the
    /// preamble's per-instance answer for a type parameter.
    priv fn _lane_query(self, n: *CallExpr, const form: string) {
        var *s = self._cg->out()
        var q  = lane_query_of(n)
        if q.t == &null {
            self._ice(
                n->range,
                "EmitIR: a lane query with no type argument; CallTyping invariant",
            )

            return
        }

        if !unwrap!(q.t)->is_dependent() && !unwrap!(q.t)->is_instantiation_dependent() {
            var v = lane_query_value(q)
            if form == "lane_count" {
                s->spell(
                    n->range,
                    "((" + self._spell._type(n->type_) + f"){v})",
                )
            } else {
                s->spell(n->range, if (v == 1) => ("true") else => "false")
            }

            return
        }

        var member = if (form == "is_vector") => ("is_vec")
                     else => (if (form == "is_mask") => ("is_mask") else => "n")
        var cast = if (form == "lane_count") => ("(" + self._spell._type(n->type_) + ")") else => ""
        s->spell(
            n->range,
            "(" + cast + "::" + LowerTargets::lane_helper(
                "q",
            ) + "<__remove_cvref(" + self._spell._type(q.t) + ")>::" + member + ")",
        )
    }

    /// `__builtin_simd_shuffle<R>(a, b, [i...])`: the backend's constant
    /// shuffle of both operands (their inner vectors for masks), each
    /// index the constant Sema checked, as the helper's template
    /// arguments, so a type parameter's R and a value parameter's index
    /// are the instance's.
    priv fn _lane_shuffle(self, n: *CallExpr) {
        var *s = self._cg->out()
        var at = n->range
        // The index list: the literal, or the init list ListLiteralLowering
        // made of it.
        var *ix?                     = strip_parens(n->args[2])
        var els: *FrozenList<*Expr>? = null
        if isa_and_present<ListLiteralExpr>(ix) {
            els = &cast<ListLiteralExpr>(unwrap!(ix))->elements
        } else if isa_and_present<InitListExpr>(ix) {
            els = &cast<InitListExpr>(unwrap!(ix))->elements
        }

        if n->type_ == &null || els == &null {
            self._ice(
                at,
                "EmitIR: a shuffle without a result type or an index list; CallTyping invariant",
            )

            return
        }

        s->spell(
            at,
            "::" + LowerTargets::lane_helper("shuf") + "<" + self._spell._type(
                n->type_,
            ),
        )

        for var i: usize = 0; i < unwrap!(els)->size(); ++i {
            s->spell(at, ", (int)(")
            self.emit((*unwrap!(els))[i])
            s->spell(at, ")")
        }

        s->spell(at, ">(")
        self.emit(n->args[0])
        s->spell(at, ", ")
        self.emit(n->args[1])
        s->spell(at, ").v")
    }
}

/// The reduction helper's operator number for `reduce_<word>`.
/// The path template argument of form call `n` whose instruction is
/// `flag`: two bits per float width, `f32` low, `f64` above (0 the
/// software path, 1 the vector instruction, 2 per lane on the scalar
/// unit; for LANE_PATH_SCALAR alone, 0 is the vector operator); the
/// helper reads the pair of its lane type.
priv fn _path_arg(n: *CallExpr, flag: u8) -> u32 {
    return _path_code(n->lane_path, flag) | (_path_code(n->lane_path_f64, flag) << 2)
}

priv fn _path_code(p: u8, flag: u8) -> u32 {
    if (p & flag) == 0 {
        return 0
    }

    return if ((p & LANE_PATH_SCALAR) != 0) => (2) else => 1
}

priv fn _reduce_op(const word: string) -> i32 {
    if word == "add" {
        return 0
    }

    if word == "mul" {
        return 1
    }

    if word == "min" {
        return 2
    }

    if word == "max" {
        return 3
    }

    if word == "and" {
        return 4
    }

    if word == "or" {
        return 5
    }

    return 6
}
