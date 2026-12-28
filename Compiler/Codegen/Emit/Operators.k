/// --- The Kairo Project --------------------- Codegen/Emit/Operators.k --- ///
///
///   EmitIR, part: operators. Unary, binary and assignment operators on
///   primitive operands, the operand forms only an instance can type (dependent
///   and duck-typed), and the compound spellings. A record operand is a call
///   OperatorLowering wrote, never an operator here.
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

import AST::DeclFacts::{
    decl_generic_params,
    peel_ref,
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
    canon_has_atomic,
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
    EnumDecl,
    GenericParamKindBound,
    InterfaceDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    BinaryOperatorExpr,
    ParenExpr,
    REMAKE_DEAD,
    REMAKE_MAYBE,
    SubscriptExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    IntegerLiteralExpr,
    NamedIdentExpr,
}
import AST::Node::Types::{
    CXXLValueRefType,
    FixedArrayType,
    GenericParamType,
    PointerType,
}
import AST::OperatorFacts::OperatorFacts
import Codegen::Emit::Calls
import Codegen::Emit::Convert
import Codegen::Emit::Ctors
import Codegen::Emit::Decls
import Codegen::Emit::EmitIR::EmitIR
import Codegen::Emit::Exprs
import Codegen::Emit::Forms
import Codegen::Emit::Lanes
import Codegen::Emit::Literals
import Codegen::Emit::Locals
import Codegen::Emit::Stmts
import Codegen::Spell::Spell::Speller
import Codegen::WrapForms::WrapForms
import Location::SourceRange::SourceRange
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

extend EmitIR {
    /// `e` has a `<T: type>` parameter's type: an operator on it is
    /// whatever the instance's type declares, a panicking user operator
    /// included, which the duck body cannot handle (as for a
    /// member call).
    prot fn _duck_operand(self, e: *Expr?) -> bool {
        if e == &null || e->type_ == &null {
            return false
        }

        var *c? = canon_unqual(e->type_)
        if c == &null || !isa<GenericParamType>(c) {
            return false
        }

        var *g = cast<GenericParamType>(c)
        if g->owner == &null {
            return false
        }

        var gps = decl_generic_params(g->owner)
        if (g->param_index as usize) >= gps.size() {
            return false
        }

        var *gp = gps[g->param_index as usize]
        return !is_null_addr(gp) && gp->kind_bound == GenericParamKindBound::Duck
    }

    /// A unary operator on a duck operand that is an operator call in the
    /// instance: not `&` / `*` (C++'s own on any T), not a mode marker or a
    /// materialized temporary, and not `++` / `--`, whose dependent form
    /// wraps T's own operator inside its lambda (_dep_update).
    prot fn _duck_unary(self, n: *UnaryOperatorExpr) -> bool {
        if n->is_mode_marker || n->materialize {
            return false
        }

        var k = n->op_token.kind
        if k == TokenKind::OpAmp || k == TokenKind::OpStar {
            return false
        }

        if k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus {
            return false
        }

        return self._duck_operand(n->operand)
    }

    /// A compound assignment on a duck operand that is not _dep_update's,
    /// which wraps T's own operator inside its lambda: `n += t` with an
    /// integer place. Plain `=` is a copy or a move, which never panics.
    prot fn _duck_compound(self, n: *AssignOperatorExpr) -> bool {
        if n->op_token.kind == TokenKind::OpEqual {
            return false
        }

        if Speller::dependent_arith(n->lhs->type_) {
            return false
        }

        return self._duck_operand(n->rhs)
    }

    /// A class, struct or union operand: a user operator that OperatorLowering
    /// must have rewritten. A plain enum is a RecordType too, and is NOT one:
    /// `==`, `<` and `as` on an `enum class` are C++'s own.
    /// An operator Sema deferred to the instance (OperatorTyping's
    /// dependent deferral: no resolved_op) on a DEPENDENT record operand:
    /// `self == other` on `Q<T>` inside `Q`'s own body. Which `operator==`
    /// it is depends on T, so clang picks it in each instantiation, as it
    /// does for a duck operand; the record's operators are emitted as C++
    /// operator members, so the plain spelling finds them.
    prot fn _deferred_record_op(self, rop: *Decl?, a: *Expr?, b: *Expr?) -> bool {
        if rop != &null {
            return false
        }

        // An operand with no type at all is a duck-typed one (`self.dyn()->
        // prev().range` under a `<T: type>` mixin): the other side's
        // operator is chosen by clang per instance, the same as for a
        // dependent type.
        if a != &null && a->type_ == &null {
            return true
        }

        if b != &null && b->type_ == &null {
            return true
        }

        return self._dep_typed(a) || self._dep_typed(b)
    }

    priv fn _dep_typed(self, e: *Expr?) -> bool {
        if e == &null || e->type_ == &null {
            return false
        }

        return unwrap!(e->type_)->is_dependent() || unwrap!(e->type_)->is_instantiation_dependent()
    }

    prot fn _record_operand(self, e: *Expr?) -> bool {
        if e == &null || e->type_ == &null {
            return false
        }

        var *c? = canon_unqual(e->type_)
        if c == &null || c->kind != TypeKind::RecordType {
            return false
        }

        var *d?  = cast<RecordType>(c)->decl
        var *en? = dyn_cast_if_present<EnumDecl>(d)
        if en != &null {
            return en->is_adt
        }

        return !isa_and_present<InterfaceDecl>(d)
    }

    /// `e` is a fixed array (a reference to one included).
    prot fn _array_operand(self, e: *Expr?) -> bool {
        if e == &null || e->type_ == &null {
            return false
        }

        return isa_and_present<FixedArrayType>(Speller::strip_ref(e->type_))
    }

    /// `a OP b` on dependent operands: both bound, then the lambda.
    priv fn _dep_binary(self, at: SourceRange, k: TokenKind, a: fn(), b: fn()) {
        var d = self._bind_depth
        self._bind_depth += 1
        var ta = LowerTargets::wrap_tmp("a", d)
        var tb = LowerTargets::wrap_tmp("b", d)
        var *s = self._cg->out()
        self._form_open(at)
        s->spell(at, "auto&& " + ta + " = (")
        a()
        s->spell(at, "); ")
        s->spell(at, "auto&& " + tb + " = (")
        b()
        s->spell(at, "); ")
        self._form_value(at)
        s->spell(at, "[&]() { ")
        WrapForms::open(self._cg->out(), at, ta, d)
        WrapForms::int_arm(self._cg->out(), at, k, ta, tb, d)
        s->spell(at, "} else { return ")
        var eop = Speller::eval_op(k)
        if eop >= 0 && self._float_routed() {
            // the instance's float arithmetic on the routines;
            // fop keeps any other type's operator
            s->spell(
                at,
                "::" + LowerTargets::lane_helper("fop") + f"<{eop}>(" + ta + ", " + tb + ")",
            )
        } else {
            WrapForms::native(self._cg->out(), at, k, ta, tb)
        }

        s->spell(at, "; } }();")
        self._form_close(at)
        self._bind_depth = d
    }

    /// A dependent place written by op `k` (`+=`, or `++`/`--` with `v`
    /// null): `({ auto& p = (place); [&]() { <int: p = wrap(p OP v)> else
    /// <p OP= v> }(); p; })`, the old value kept for a postfix that is read.
    priv fn _dep_update(self,
                        at:      SourceRange,
                        n:       *Expr,
                        place:   *Expr,
                        k:       TokenKind,
                        v:       *Expr?,
                        incdec:  bool,
                        postfix: bool) {
        var d = self._bind_depth
        self._bind_depth += 1
        var p        = LowerTargets::wrap_tmp("p", d)
        var tb       = LowerTargets::wrap_tmp("b", d)
        var o        = LowerTargets::wrap_tmp("o", d)
        var *s       = self._cg->out()
        var stmt     = self._stmt_node == n
        var old      = postfix && !stmt
        var as_place = !old && !stmt && n->value_category == Expr::ValueCategory::LValue
        // T's own operator in the non-integer arm may be a user operator that
        // panics, and its result is discarded here: checked as a duck member
        // call is, or as an operator on an untyped value.
        var np = self._nopanic_tag(
            n,
            self._duck_operand(place) || v != &null && self._duck_operand(v),
        )

        if as_place {
            s->spell(at, "(*")
        }

        self._form_open(at)
        s->spell(at, "auto& " + p + " = (")
        self.emit(place)
        s->spell(at, "); ")
        if !incdec {
            s->spell(at, "auto&& " + tb + " = (")
            self.emit(unwrap!(v))
            s->spell(at, "); ")
        }

        if old {
            s->spell(at, "auto " + o + " = " + p + "; ")
        }

        s->spell(at, "[&]() { ")
        WrapForms::open(self._cg->out(), at, p, d)
        var uu  = LowerTargets::wrap_tmp("U", d)
        var one = "static_cast<" + uu + ">(1)"
        if incdec {
            var sym = if (k == TokenKind::OpPlus) => ("+") else => "-"
            s->spell(
                at,
                p.copy() + " = static_cast<" + LowerTargets::wrap_tmp(
                    "T",
                    d,
                ) + ">(static_cast<" + uu + ">(" + p + ") " + sym + " " + one + "); } else { ",
            )

            var incop = (if (k == TokenKind::OpPlus) => ("++") else => "--") + p
            s->spell(at, np + incop + "; } }();")
        } else {
            // The integer arm returns the new value; the lambda stores it.
            s->spell(at, p.copy() + " = [&]() { ")
            WrapForms::int_arm(self._cg->out(), at, k, p, tb, d)
            s->spell(at, "}(); } else { ")
            var cop = p.copy() + " " + OperatorFacts::cxx_symbol(
                OperatorFacts::compound_of(k),
            ) + " " + tb
            var eop = Speller::eval_op(k)
            if eop >= 0 && self._float_routed() {
                cop = p.copy() + " = ::" + LowerTargets::lane_helper(
                    "fop",
                ) + f"<{eop}>(" + p + ", " + tb + ")"
            }

            s->spell(at, np + cop + "; } }();")
        }

        if !stmt {
            s->spell(at, " ")
            self._form_value(at)
            if old {
                s->spell(at, o + ";")
            } else {
                s->spell(
                    at,
                    (if (as_place) => (Speller::address_of(place->type_, p)) else => p) + ";",
                )
            }
        }

        self._form_close(at)
        if as_place {
            s->spell(at, ")")
        }

        self._bind_depth = d
    }

    /// The `@inout` marker's argument: its operand, the place itself; or,
    /// where Sema bound a view of an array or vector (the marker typed as
    /// the slice, Conversion::inout_slice_view), a slice over the operand's
    /// storage materialized for the call. The slice lives to the `;`, and
    /// the callee's `T&` binds it.
    prot fn _mode_marker_arg(self, n: *UnaryOperatorExpr) {
        var *have? = if (n->operand->type_ != &null) => (canon_unqual(
                         n->operand->type_,
                     ))
                     else => &null
        var *want? = if (n->type_ != &null) => (canon_unqual(n->type_)) else => &null
        if have == &null || want == &null || have == want {
            self.emit(n->operand)
            return
        }

        // static_cast names the slice: the helper deduces from its
        // argument, and a vector converts only through its `op as`
        self._cg->out()->spell(
            n->range,
            "(*::" + LowerTargets::tmp_addr() + "(static_cast<" + self._spell._type(
                want,
            ) + ">(",
        )

        self._value(n->operand, want)
        self._cg->out()->spell(n->range, ")))")
    }

    /// `e`, a pointer, as the operand of a read or a step: through its
    /// object's type where a void form spells the pointer `void*`
    /// (Speller::void_form_object).
    prot fn _object_ptr(self, e: *Expr) {
        var t = self._spell.void_form_object(e->type_)
        if t.size() == 0 {
            self.emit(e)
            return
        }

        self._cg->out()->spell(e->range, "static_cast<" + t + "*>(")
        self.emit(e)
        self._cg->out()->spell(e->range, ")")
    }

    /// `n`, a step in place (`p += by`, `p -= by`, `++p`, `p--`: `by` null for
    /// one) of a pointer a void form spells `void*`. False for any other. The
    /// unit's stride is 0, so `p` is assigned itself, stepped through its
    /// object (_object_ptr), and is the value of every form, postfix too. A
    /// place that is no local is bound once, as _compound_form binds it.
    priv fn _void_step(self, n: *Expr, p: *Expr, const sign: string, by: *Expr?) -> bool {
        var t = self._spell.void_form_object(p->type_)
        if t.size() == 0 {
            return false
        }

        var *s   = self._cg->out()
        var at   = n->range
        var bind = !self._is_local_place(p)
        var d    = self._bind_depth
        var nm   = LowerTargets::wrap_tmp("p", d)
        var back = bind && self._stmt_node != n && n->value_category == Expr::ValueCategory::LValue
        if back {
            s->spell(at, "(*")
        }

        if bind {
            self._bind_depth += 1
            self._form_open(at)
            s->spell(at, "auto& " + nm + " = (")
            self.emit(p)
            s->spell(
                at,
                "); " + nm + " = static_cast<" + t + "*>(" + nm + ") " + sign + " (",
            )
        } else {
            s->spell(at, "(")
            self.emit(p)
            s->spell(at, " = static_cast<" + t + "*>(")
            self.emit(p)
            s->spell(at, ") " + sign + " (")
        }

        if by != &null {
            self.emit(unwrap!(by))
        } else {
            s->spell(at, "1")
        }

        s->spell(at, if (bind) => (");") else => "))")
        if back {
            s->spell(at, " " + Speller::address_of(p->type_, nm) + ";")
        }

        if bind {
            self._form_close(at)
            self._bind_depth = d
        }

        if back {
            s->spell(at, ")")
        }

        return true
    }

    prot fn _unary(self, n: *UnaryOperatorExpr) {
        if n->is_mode_marker {
            self._mode_marker_arg(n)
            return
        }

        if n->deferred {
            self._deferred(n)
            return
        }

        if n->materialize {
            // a lane or bit-field read is an lvalue no reference binds: copy it
            // out first
            var lane = self._lane_place(n->operand) != &null
                || self._bitfield_chain(self._strip(n->operand)) != &null
            var open  = "::" + LowerTargets::tmp_addr() + "("
            var close = ")"
            if lane {
                open = open + "static_cast<" + self._spell._type(
                    n->operand->type_,
                ) + ">("
                close = "))"
            }

            self._cg->out()->spell(n->range, open)
            self.emit(n->operand)
            self._cg->out()->spell(n->range, close)
            return
        }

        var *neg_lit? = self._negated_int_lit(n)
        if neg_lit != &null {
            self._cg->out()->spell(n->range, self._lit_text(unwrap!(neg_lit), true))

            return
        }

        if self._lane_unary(n) || self._lane_incdec(n) {
            return
        }

        var k             = n->op_token.kind
        var addr_or_deref = k == TokenKind::OpAmp || k == TokenKind::OpStar
        if self._record_operand(n->operand)
            && !addr_or_deref
            && !self._deferred_record_op(n->resolved_op, n->operand, &null) {
            self._ice(
                n->range,
                "EmitIR: user operator; OperatorLowering must rewrite it into a call",
            )
        }

        var incdec = k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus
        if incdec {
            self._not_atomic(n->operand)
        }

        var negnot = n->is_prefix() && (k == TokenKind::OpMinus || k == TokenKind::OpTilde)
        if n->no_wrap && (!(incdec || negnot) || !self._wraps(n->operand->type_)) {
            self._ice(
                n->range,
                "EmitIR: no_wrap on an operator that has no wrap form",
            )
        }

        if !n->no_wrap && incdec && self._wraps(n->operand->type_) {
            self._incdec_form(n)
            return
        }

        if incdec
            && self._void_step(
                n,
                n->operand,
                (if (k == TokenKind::OpPlusPlus) => ("+") else => "-"),
                &null,
            ) {
            return
        }

        if !n->no_wrap && incdec && Speller::dependent_arith(n->operand->type_) {
            self._dep_update(
                n->range,
                n,
                n->operand,
                if (k == TokenKind::OpPlusPlus) => (TokenKind::OpPlus) else => TokenKind::OpMinus,
                &null,
                true,
                n->is_postfix(),
            )

            return
        }

        // `-L` on a literal cannot overflow (the one that could, the minimum,
        // was _negated_int_lit's): C++'s own `-`.
        var *lit_opnd = n->operand
        while !is_null_addr(lit_opnd) && isa<ParenExpr>(lit_opnd) {
            lit_opnd = cast<ParenExpr>(lit_opnd)->inner
        }

        var neg_of_lit = k == TokenKind::OpMinus
            && !is_null_addr(lit_opnd)
            && isa<IntegerLiteralExpr>(lit_opnd)
        if !n->no_wrap && negnot && Speller::dependent_arith(n->operand->type_) {
            // `-a` is `0 - a` on the carrier; `~a` is its own (an integer's
            // `~` promotes, so the arm casts it back).
            var d = self._bind_depth
            self._bind_depth += 1
            var ta = LowerTargets::wrap_tmp("a", d)
            var tt = LowerTargets::wrap_tmp("T", d)
            var uu = LowerTargets::wrap_tmp("U", d)
            var *s = self._cg->out()
            self._form_open(n->range)
            s->spell(n->range, "auto&& " + ta + " = (")
            self.emit(n->operand)
            s->spell(n->range, "); ")
            self._form_value(n->range)
            s->spell(n->range, "[&]() { ")
            WrapForms::open(self._cg->out(), n->range, ta, d)
            if k == TokenKind::OpMinus {
                s->spell(
                    n->range,
                    "return static_cast<" + tt + ">(static_cast<" + uu + ">(0) - static_cast<" + uu + ">(" + ta + ")); } else { return -" + ta + "; } }();",
                )
            } else {
                s->spell(
                    n->range,
                    "return static_cast<" + tt + ">(~static_cast<" + uu + ">(" + ta + ")); } else { return ~" + ta + "; } }();",
                )
            }

            self._form_close(n->range)
            self._bind_depth = d
            return
        }

        if !n->no_wrap
            && negnot
            && !neg_of_lit
            && self._wraps_bits(n->type_)
            && self._wraps_bits(n->operand->type_) {
            var ts = self._spell._type(Speller::strip_ref(n->type_))
            var u  = self._spell.wrap_carrier(n->type_)
            self._sc(n->range, ts)
            if k == TokenKind::OpMinus {
                self._sc(n->range, u)
                self._cg->out()->spell(n->range, "0) - ")
            } else {
                self._cg->out()->spell(n->range, "~")
            }

            self._sc(n->range, u)
            self.emit(n->operand)
            self._cg->out()->spell(n->range, "))")
            return
        }

        // `const &x` is `const T*` in C++ too: a bare `&x` is a `T*`, and
        // clang would pick a C++ overload on `T*` over the `const T*` one
        // Sema chose.
        var as_const = n->const_addr && n->type_ != &null
        if as_const {
            self._sc(n->range, self._spell._type(Speller::strip_ref(n->type_)))
        }

        // `&a` of an array points at its record (Speller's pointee rule):
        // a raw array's address is reinterpreted, layout-identical; a
        // record's (a field typed by a parameter bound to an array, `*p`)
        // passes through.
        var arr_addr = k == TokenKind::OpAmp && n->is_prefix() && self._array_operand(n->operand)
        if arr_addr {
            self._cg->out()->spell(
                n->range,
                "::" + LowerTargets::array_record_ptr(),
            )
        }

        var close = if (k == TokenKind::OpAmp && n->is_prefix()) => (Speller::address_close(
                        n->operand->type_,
                    ))
                    else => ""

        self._cg->out()->spell(n->range, "(")
        if close.size() > 0 {
            self._cg->out()->spell(
                n->range,
                Speller::address_open(n->operand->type_),
            )
        } else if n->is_prefix() {
            self._cg->out()->create(n->op_token)
        }

        if k == TokenKind::OpStar {
            self._object_ptr(n->operand)
        } else {
            self.emit(n->operand)
        }

        if n->is_postfix() {
            self._cg->out()->create(n->op_token)
        }

        self._cg->out()->spell(n->range, close + ")")
        if as_const {
            self._cg->out()->spell(n->range, ")")
        }
    }

    prot fn _binary(self, n: *BinaryOperatorExpr) {
        // `typeof T == U`: the operands are types, never values; clang
        // answers the comparison, per instance in a template.
        if n->type_cmp_lhs != &null {
            self._cg->out()->spell(
                n->range,
                "(" + self._spell.type_cmp_text(n) + ")",
            )

            return
        }

        if n->op_token.kind == TokenKind::OpEqualEqualEqual {
            self._ice(n->range, "EmitIR: `===`; CoalesceLowering owns it")
        }

        if self._lane_binary(n) {
            return
        }

        if (self._record_operand(n->lhs) || self._record_operand(n->rhs))
            && !self._deferred_record_op(n->resolved_op, n->lhs, n->rhs) {
            self._ice(
                n->range,
                "EmitIR: user operator; OperatorLowering must rewrite it into a call",
            )
        }

        var k = n->op_token.kind
        // `p + i`, `p - i`, `p - q`
        if (k == TokenKind::OpPlus || k == TokenKind::OpMinus)
            && (self._spell.void_form_object(n->lhs->type_).size() > 0
                || self._spell.void_form_object(n->rhs->type_).size() > 0) {
            var to = if (self._type_is_pointer(n->type_)) => (self._spell._type(
                         Speller::strip_ref(n->type_),
                     ))
                     else => ""
            if to.size() > 0 {
                self._sc(n->range, to)
            }

            self._cg->out()->spell(n->range, "(")
            self._object_ptr(n->lhs)
            self._cg->out()->create(n->op_token)
            self._object_ptr(n->rhs)
            self._cg->out()->spell(
                n->range,
                if (to.size() > 0) => ("))") else => ")",
            )

            return
        }

        // float `+ - * /` in an eval context goes through fop, so a NaN
        // result or a zero divisor evaluates as at run time; on x87 at
        // run time too, which would round it twice
        var eop = Speller::eval_op(k)
        if eop >= 0 && Speller::ieee_float(n->type_) && self._float_routed() {
            self._cg->out()->spell(
                n->range,
                "::" + LowerTargets::lane_helper("fop") + f"<{eop}>(",
            )

            // prvalues: a lane read is no object a reference binds
            var ft = "static_cast<" + self._spell._type(n->type_) + ">("
            self._cg->out()->spell(n->range, ft)
            self._value(n->lhs, n->type_)
            self._cg->out()->spell(n->range, "), " + ft)
            self._value(n->rhs, n->type_)
            self._cg->out()->spell(n->range, "))")
            return
        }

        var shift = k == TokenKind::OpLessLess || k == TokenKind::OpGreaterGreater
        var ints  = self._int_operands(n)
        if n->no_wrap && ints && shift {
            // A count proven in [0, W) (SHIFT spec §4): no mask. A constant
            // count past the width is Sema's error, so reaching here with
            // one is a setter's bug.
            var *cnt? = dyn_cast_if_present<IntegerLiteralExpr>(
                self._strip(n->rhs),
            )

            if cnt != &null
                && (cnt->get_value_hi() != (0 as u64)
                    || cnt->get_value_lo() >= (Speller::int_width(n->type_) as u64)) {
                self._ice(
                    n->range,
                    "EmitIR: no_wrap on a shift with an out-of-range constant count",
                )
            }

            self._shift_form(
                n->range,
                k,
                fn () { self.emit(n->lhs) },
                fn () { self.emit(n->rhs) },
                n->type_,
                true,
            )

            return
        }

        if n->no_wrap {
            var nw_ok = ints
                && (k == TokenKind::OpPlus || k == TokenKind::OpMinus || k == TokenKind::OpStar)
            if !nw_ok {
                self._ice(
                    n->range,
                    "EmitIR: no_wrap on an operator that has no wrap form",
                )
            }
        } else if self._chain_form(n) {
            return
        } else if ints && self._has_wrap_form(k, n->type_) {
            self._op_form(
                n->range,
                k,
                fn () { self.emit(n->lhs) },
                fn () { self.emit(n->rhs) },
                n->type_,
            )

            return
        } else if Speller::dependent_arith(n->lhs->type_)
            && (shift || Speller::dependent_arith(n->rhs->type_))
            && (k == TokenKind::OpPlus
                || k == TokenKind::OpMinus
                || k == TokenKind::OpStar
                || k == TokenKind::OpSlash
                || k == TokenKind::OpPercent
                || shift) {
            self._dep_binary(
                n->range,
                k,
                fn () { self.emit(n->lhs) },
                fn () { self.emit(n->rhs) },
            )

            return
        }

        if self._derived_dependent_op(
            n->resolved_op,
            n->lhs,
            n->rhs,
            self._compound_op_of_binary(k),
        ) {
            // `a + b` where an operand is the instance's: its type may define
            // only `op +=`, which OperatorLowering would have derived `+`
            // from, and C++ has no such `operator+`. The result is built
            // from `a` as it was passed: a temporary moves, so a MOVE type,
            // which has no copy, is not copied.
            var *s = self._cg->out()
            var a  = LowerTargets::op_lambda_lhs()
            var b  = LowerTargets::op_lambda_rhs()
            var t  = LowerTargets::op_lambda_tmp()
            var np = self._nopanic_tag(
                n,
                self._duck_operand(n->lhs) || self._duck_operand(n->rhs),
            )

            // Parenthesized: as a subscript index, `v[[](...)]` opens a C++ attribute.
            s->spell(n->range, "([](auto&& " + a + ", auto&& " + b + ") { ")
            if k == TokenKind::OpSlash || k == TokenKind::OpPercent {
                WrapForms::mixed_div(
                    s,
                    n->range,
                    k,
                    a,
                    b,
                    self._bind_depth,
                    false,
                )
            }

            s->spell(n->range, "if constexpr (requires { " + a + " ")

            s->create(n->op_token)
            s->spell(n->range, " " + b + "; }) { return (" + a + " ")
            s->create(n->op_token)
            s->spell(
                n->range,
                " " + b + "); } else { auto " + t + " = static_cast<decltype(" + a + ")&&>(" + a + "); " + np + t + " " + OperatorFacts::cxx_symbol(
                    self._compound_op_of_binary(k),
                ) + " " + b + "; return " + t + "; } }(",
            )

            // A sequencing snapshot (`auto __kairo_ord0 = a;`) stands for the
            // temporary it holds, which nothing reads after this operator:
            // passed as the lvalue it is, `__kt` would copy it, and a MOVE
            // type (a string) has no copy.
            var lhs_snap = self._snapshot_local(n->lhs)
            if lhs_snap {
                s->spell(n->range, "static_cast<decltype(")
                self.emit(n->lhs)
                s->spell(n->range, ")&&>(")
            }

            self.emit(n->lhs)
            if lhs_snap {
                s->spell(n->range, ")")
            }

            s->spell(n->range, ", ")
            self.emit(n->rhs)
            s->spell(n->range, "))")
            return
        }

        if k == TokenKind::OpLessEqualGreater
            && self._cmp3_scalar(n->lhs->type_)
            && self._cmp3_scalar(n->rhs->type_) {
            // A primitive `<=>` is the Ordering lang item (OperatorTyping),
            // but C++'s answers a `std::strong_ordering`, which converts to no
            // enum and is only there when the C++ file that includes this one
            // has <compare>. The sign off `>` and `<` picks the variant
            // (-1 / 0 / 1, Lib/builtin/base/ordering.k): each operand is
            // evaluated once and the lambda stays constant-evaluable.
            // Parenthesized: as a subscript index, `v[[](...)]` opens a C++ attribute.
            // A NaN operand, neither above nor below, is Equal, as it is
            // through an Ord bound.
            var *s  = self._cg->out()
            var ret = self._spell._type(n->type_)
            s->spell(
                n->range,
                "([](auto const& __ka, auto const& __kb) { return static_cast<" + ret + ">((__ka > __kb) - (__ka < __kb)); }(",
            )

            self._operand(n->lhs, n->rhs)
            s->spell(n->range, ", ")
            self._operand(n->rhs, n->lhs)
            s->spell(n->range, "))")
            return
        }

        if n->nullable_eq {
            self._nullable_compare(n)
            return
        }

        if self._entry_compare(n) {
            return
        }

        self._cg->out()->spell(n->range, "(")
        self._operand(n->lhs, n->rhs, n->cmp_type)
        self._cg->out()->create(n->op_token)
        self._operand(n->rhs, n->lhs, n->cmp_type)
        self._cg->out()->spell(n->range, ")")
    }

    /// `n`'s operands and result are integers (a byte too), so it is spelled
    /// by the wrap rules; a shift's count is not looked at.
    priv fn _int_operands(self, n: *BinaryOperatorExpr) -> bool {
        var k = n->op_token.kind
        return self._wraps_bits(n->type_)
            && self._wraps_bits(n->lhs->type_)
            && (k == TokenKind::OpLessLess
                || k == TokenKind::OpGreaterGreater
                || self._wraps_bits(n->rhs->type_))
    }

    /// The left operand of `n` when the two are steps of one chain: both
    /// `+` / `-`, or the same one of `* & | ^ && ||`, with one result type
    /// and builtin operands. On integers the inner step's cast back to T and
    /// out again changes no bit of T: `+ - *` are exact modulo 2^W, and
    /// `& | ^` of sign- or zero-extended values is the extended result. Every
    /// other step is C++'s own operator, which groups to the left with or
    /// without the brackets. Null otherwise.
    priv fn _chain_step(self, n: *BinaryOperatorExpr) -> *BinaryOperatorExpr? {
        var *l? = dyn_cast_if_present<BinaryOperatorExpr>(self._strip(n->lhs))
        if l == &null || l->type_cmp_lhs != &null || l->no_wrap || n->no_wrap {
            return &null
        }

        var k  = n->op_token.kind
        var lk = l->op_token.kind
        var sums = (k == TokenKind::OpPlus || k == TokenKind::OpMinus)
            && (lk == TokenKind::OpPlus || lk == TokenKind::OpMinus)
        var same = k == lk
            && (k == TokenKind::OpStar
                || Self::_bitwise(k)
                || k == TokenKind::OpAmpAmp
                || k == TokenKind::OpPipePipe)
        if !sums && !same {
            return &null
        }

        if Speller::strip_ref(l->type_) != Speller::strip_ref(n->type_)
            || self._int_operands(l) != self._int_operands(n) {
            return &null
        }

        var builtin = self._chain_operand(n->rhs->type_)
            && self._chain_operand(l->lhs->type_)
            && self._chain_operand(l->rhs->type_)
        return if (builtin) => (l) else => &null
    }

    priv fn _chain_operand(self, t: *Type?) -> bool {
        return self._cmp3_scalar(t) || self._is_byte(t)
    }

    /// The chain `n` ends (_chain_step) as one flat C++ expression,
    /// `static_cast<T>(static_cast<U>(a) + static_cast<U>(b) - ...)`, or
    /// `(a && b && ...)` for an operator with no wrap form: nested forms open
    /// one or two brackets a step, and clang stops at -fbracket-depth=2048.
    /// False, with nothing emitted, when `n` is no chain; one with no wrap
    /// form keeps a bracket per step until it is long.
    priv fn _chain_form(self, n: *BinaryOperatorExpr) -> bool {
        var steps: [*BinaryOperatorExpr]
        var *cur?                        = n
        while cur != &null {
            steps.push(unwrap!(cur))
            cur = self._chain_step(unwrap!(cur))
        }

        var k     = n->op_token.kind
        var wraps = self._int_operands(n) && self._has_wrap_form(k, n->type_)
        if steps.size() < (if (wraps) => (2 as usize) else => (16 as usize)) {
            return false
        }

        var *s     = self._cg->out()
        var *first = steps[steps.size() - 1]
        if !wraps {
            s->spell(n->range, "(")
            self._operand(first->lhs, first->rhs, first->cmp_type)
            for var i = steps.size(); i > 0; --i {
                var *st = steps[i - 1]
                s->create(st->op_token)
                self._operand(st->rhs, st->lhs, st->cmp_type)
            }

            s->spell(n->range, ")")
            return true
        }

        // each operand as _op_form opens it
        var open = "static_cast<" + self._spell.wrap_carrier(n->type_) + ">("
        if Self::_bitwise(k) && !self._is_byte(n->type_) {
            open = "("
        }

        self._sc(n->range, self._spell._type(Speller::strip_ref(n->type_)))
        s->spell(n->range, open)
        self.emit(first->lhs)
        s->spell(n->range, ")")
        for var i = steps.size(); i > 0; --i {
            var *st = steps[i - 1]
            s->spell(
                st->range,
                " " + OperatorFacts::cxx_symbol(st->op_token.kind) + " ",
            )

            s->spell(st->range, open)
            self.emit(st->rhs)
            s->spell(st->range, ")")
        }

        s->spell(n->range, ")")
        return true
    }

    /// Operand `e` of a builtin binary operator whose other operand is
    /// `other`. An f8e4m3 / f8e5m2 beside a wider float is widened to it
    /// (the conversion lattice's W) in so many words: the f8 formats are
    /// classes in C++, where `a + w` would weigh the class's `operator+`
    /// against the built-in one and find the call ambiguous. Every other
    /// pair of operands is C++'s own promotion, the same one. `want`, when
    /// set, is the type Sema compares both operands as
    /// (BinaryOperatorExpr::cmp_type): `e` is converted to it.
    priv fn _operand(self, e: *Expr, other: *Expr?, want: *Type? = null) {
        if want != &null {
            self._value(e, want)
            return
        }

        if other != &null
            && self._f8(e->type_)
            && !self._f8(other->type_)
            && self._float(other->type_) {
            self._value(e, unwrap!(Speller::strip_ref(other->type_)))
            return
        }

        // `h.p == &a`: an imported `int (*)[2]` beside the record pointer
        if self._arr_alias_read(e) {
            self._arr_ptr_wrap(e)
            return
        }

        self.emit(e)
    }

    priv fn _f8(self, t: *Type?) -> bool {
        var *c? = Speller::strip_ref(t)
        if c == &null || !isa<BuiltinType>(c) {
            return false
        }

        var b = cast<BuiltinType>(c)->builtin
        return b == BuiltinKind::F8E4M3 || b == BuiltinKind::F8E5M2
    }

    /// `::<tag>(), ` for a statement `a OP= b` in the form of operator `n`: the
    /// statement drops its result, so a panic result is refused there
    /// (_nopanic_op_kind). "" where nothing has to be checked.
    priv fn _nopanic_tag(self, n: *Expr, duck: bool) -> string {
        var k = self._nopanic_op_kind(n, duck)
        if k == 0 {
            return ""
        }

        return "::" + (if (k == 2) => (LowerTargets::nopanic_untyped_call())
                       else => LowerTargets::nopanic_call()) + "(), "
    }

    /// An arithmetic, bitwise or shift operator `k` as its compound form's
    /// kind, or TkUnknown for any other (a comparison, a logical operator).
    priv fn _compound_op_of_binary(self, k: TokenKind) -> TokenKind {
        match k {
            case TokenKind::KwXor, TokenKind::KwBitand, TokenKind::KwBitor {
                return TokenKind::TkUnknown
            } default {
                return OperatorFacts::compound_of(k)
            }
        }
    }

    /// An operator no Sema rule bound (`ro` null) whose operand the instance
    /// types: left as written, it needs the C++ operator its type may not
    /// declare, the second of the pair OperatorLowering derives from. `ck`
    /// is the compound twin, TkUnknown for an operator with none.
    priv fn _derived_dependent_op(self, ro: *Decl?, a: *Expr, b: *Expr, ck: TokenKind) -> bool {
        if ro != &null || ck == TokenKind::TkUnknown {
            return false
        }

        return self._unknown_typed(a) || self._unknown_typed(b)
    }

    /// `e` names a local bound as an `auto` copy (VariableDecl::auto_copy).
    /// The one such local an operand of a derived operator can name is
    /// SequenceLowering's snapshot of that operand, whose one reader is the
    /// operator it was bound for; a loop's `auto` range and iterator locals
    /// are never an operator's operand.
    priv fn _snapshot_local(self, e: *Expr) -> bool {
        var *ni? = dyn_cast<NamedIdentExpr>(e)
        if ni == &null {
            return false
        }

        var *vd? = dyn_cast_if_present<VariableDecl>(ni->resolved_decl)
        return vd != &null && vd->auto_copy
    }

    priv fn _unknown_typed(self, e: *Expr?) -> bool {
        if e == &null {
            return false
        }

        var *t? = e->type_
        return t == &null || t->is_dependent() || t->is_instantiation_dependent()
    }

    /// `e` is the place an operator writes. An atomic one is written by its
    /// helpers alone: every printer below reads the place and writes it back.
    priv fn _not_atomic(self, e: *Expr) {
        var *t? = e->type_
        if t != &null && canon_has_atomic(peel_ref(unwrap!(t)->canonical)) {
            self._ice(
                e->range,
                "EmitIR: an atomic place written by an operator; AtomicLowering owns it",
            )
        }
    }

    prot fn _assign(self, n: *AssignOperatorExpr) {
        if (n->remake & (REMAKE_DEAD | REMAKE_MAYBE)) != 0 {
            self._remake(n)
            return
        }

        // S_pre's `self.x = e` fills x's slot: `init` for a const field (its
        // one assignment, CtorInitCheck), `put` for a `var` one, which S_pre
        // may assign again.
        if self._ci_pre && n->op_token.kind == TokenKind::OpEqual && n->ci_elem_init {
            // `self.f[k] = e` that builds element k of an array field built
            // element by element (CtorInitCheck): the element does not exist
            // yet, so it is constructed in the slot, not assigned. In place,
            // so e runs exactly where it is written.
            var *sub? = dyn_cast<SubscriptExpr>(n->lhs)
            var esi   = usize::MAX
            if sub != &null {
                var *ef? = self._self_field(sub->base)
                if ef != &null {
                    esi = self._slot_of(ef, true)
                }
            }

            if esi == usize::MAX {
                self._ice(
                    n->range,
                    "EmitIR: an element write that builds a field with no slot; CtorInitCheck gate failure",
                )

                return
            }

            self._cg->out()->spell(
                n->range,
                LowerTargets::ctor_slot_arg() + "." + self._slot_name(
                    esi,
                ) + "." + LowerTargets::ctor_slot_init_at() + "(",
            )

            self.emit(unwrap!(sub)->index)
            self._cg->out()->spell(n->range, ", ")
            self._value(n->rhs, n->lhs->type_)
            self._cg->out()->spell(n->range, ")")
            return
        }

        if self._ci_pre && n->op_token.kind == TokenKind::OpEqual {
            var *f? = self._self_field(n->lhs)
            // A base's field exists in S_pre (the base is built first): it
            // is assigned in place.
            if f != &null && self._inherited_field(f) {
                f = &null
            }

            if f != &null {
                var si = self._slot_of(f, true)
                if si == usize::MAX {
                    self._ice(
                        n->range,
                        "EmitIR: S_pre assigns a field with no slot; CtorInitCheck gate failure",
                    )
                }

                // An array is written once (CtorInitCheck), and its slot has
                // no `put`: an array has no `=`. A first write (ci_init)
                // builds the value, so it never needs T's `op =`.
                var once = f->is_const() || n->ci_init || self._array_extent(f->type_) != u64::MAX
                var put_fn = "." + (if (once) => (LowerTargets::ctor_slot_init())
                                    else => LowerTargets::ctor_slot_put()) + "("
                self._cg->out()->spell(
                    n->range,
                    LowerTargets::ctor_slot_arg() + "." + self._slot_name(si) + put_fn,
                )

                self._slot_value(n->rhs, f->type_, n->range)
                self._cg->out()->spell(n->range, ")")
                return
            }
        }

        self._not_atomic(n->lhs)
        if self._lane_assign(n) {
            return
        }

        // Plain `=` on records is copy/move assignment; CopyMoveLowering
        // decides which. Compound assignment on a record is a user operator.
        if n->op_token.kind != TokenKind::OpEqual {
            if (self._record_operand(n->lhs) || self._record_operand(n->rhs))
                && !self._deferred_record_op(n->resolved_op, n->lhs, n->rhs) {
                self._ice(
                    n->range,
                    "EmitIR: compound assignment on a record; OperatorLowering owns it",
                )
            }

            if (n->op_token.kind == TokenKind::OpPlusEqual
                || n->op_token.kind == TokenKind::OpMinusEqual)
                && self._void_step(
                    n,
                    n->lhs,
                    (if (n->op_token.kind == TokenKind::OpPlusEqual) => ("+") else => "-"),
                    n->rhs,
                ) {
                return
            }

            var ck     = self._compound_op(n->op_token.kind, n->lhs->type_)
            var cshift = ck == TokenKind::OpLessLess || ck == TokenKind::OpGreaterGreater
            if ck != TokenKind::TkUnknown
                && self._wraps_bits(n->lhs->type_)
                && (cshift || self._wraps_bits(n->rhs->type_)) {
                self._compound_form(n, ck)
                return
            }

            var eop = Speller::eval_op(ck)
            if eop >= 0 && Speller::ieee_float(n->lhs->type_) && self._float_routed() {
                self._cg->out()->spell(
                    n->range,
                    "(::" + LowerTargets::lane_helper("fopa") + f"<{eop}>(",
                )

                self.emit(n->lhs)
                self._cg->out()->spell(n->range, ", ")
                self._value(n->rhs, n->lhs->type_)
                self._cg->out()->spell(n->range, "))")
                return
            }

            if ck != TokenKind::TkUnknown && self._wide_float(n->lhs->type_) {
                self._wide_compound(n, ck)
                return
            }

            // An untyped place's shift is one too: an integer instance masks
            // the count, as it does for a typed one.
            if ck != TokenKind::TkUnknown
                && (Speller::dependent_arith(n->lhs->type_) || cshift && n->lhs->type_ == &null)
                && (cshift || Speller::dependent_arith(n->rhs->type_)) {
                self._dep_update(n->range, n, n->lhs, ck, n->rhs, false, false)

                return
            }
        }

        // Through a C++ reference (`v[0] = x` of an imported container,
        // whose `operator[]` returns `T&`) the value written is a T: a
        // converted right side is cast to the referee, never to the
        // reference, which a temporary cannot bind.
        var *want? = n->lhs->type_
        if want != &null
            && want->canonical != &null
            && isa_and_present<CXXLValueRefType>(want->canonical) {
            want = cast<CXXLValueRefType>(unwrap!(want->canonical))->referee
        }

        // `p += n` on a pointer: n is the integer offset C++ scales by
        // sizeof T (OperatorTyping::_type_pointer_op), never a value of the
        // pointer's type, so it is not converted to it.
        if n->op_token.kind != TokenKind::OpEqual
            && want != &null
            && want->canonical != &null
            && isa_and_present<PointerType>(canon_unqual(want->canonical)) {
            self._cg->out()->spell(n->range, "(")
            self.emit(n->lhs)
            self._cg->out()->create(n->op_token)
            self.emit(n->rhs)
            self._cg->out()->spell(n->range, ")")
            return
        }

        var ck2 = n->op_token.kind
        var arith_eq = ck2 == TokenKind::OpPlusEqual
            || ck2 == TokenKind::OpMinusEqual
            || ck2 == TokenKind::OpStarEqual
            || ck2 == TokenKind::OpSlashEqual
            || ck2 == TokenKind::OpPercentEqual
            || ck2 == TokenKind::OpAmpEqual
            || ck2 == TokenKind::OpPipeEqual
            || ck2 == TokenKind::OpCaretEqual
        var div_eq = ck2 == TokenKind::OpSlashEqual || ck2 == TokenKind::OpPercentEqual
        if arith_eq
            && n->resolved_op == &null
            && (self._unknown_typed(n->lhs) || div_eq && self._unknown_typed(n->rhs)) {
            // `a |= b` on the instance's type: C++ has the compound operator
            // only if the type declares it (an enum never does), and Kairo
            // takes `a = a | b` from the plain one.
            var *s = self._cg->out()
            var a  = LowerTargets::op_lambda_lhs()
            var b  = LowerTargets::op_lambda_rhs()
            s->spell(
                n->range,
                "([](auto& " + a + ", auto&& " + b + ") -> decltype(auto) { ",
            )

            if div_eq {
                WrapForms::mixed_div(
                    s,
                    n->range,
                    OperatorFacts::compound_base(ck2),
                    a,
                    b,
                    self._bind_depth,
                    true,
                )
            }

            s->spell(n->range, "if constexpr (requires { " + a + " ")

            s->create(n->op_token)
            s->spell(n->range, " " + b + "; }) { return (" + a + " ")
            s->create(n->op_token)
            s->spell(
                n->range,
                " " + b + "); } else { " + a + " = " + a + " " + OperatorFacts::cxx_symbol(
                    OperatorFacts::compound_base(ck2),
                ) + " " + b + "; return (" + a + "); } }(",
            )

            self.emit(n->lhs)
            s->spell(n->range, ", ")
            self._value(n->rhs, want)
            s->spell(n->range, "))")
            return
        }

        self._cg->out()->spell(n->range, "(")
        self.emit(n->lhs)
        self._cg->out()->create(n->op_token)
        if n->op_token.kind == TokenKind::OpEqual {
            self._field_value(n->rhs, want, self._field_of(n->lhs))
        } else {
            self._value(n->rhs, want)
        }

        self._cg->out()->spell(n->range, ")")
    }
}
