/// --- The Kairo Project ------------------------ Sema/Lower/CopyMove.k --- ///
///
/// Select and insert @copy / @move constructors at each use.
///
///   \detail
///     Replaces C++'s rule of five: every initialization, assignment, and
///     argument pass resolves to exactly one of the annotated
///     constructors, or to a trivial bitwise copy when the type permits
///     it. The destroy half needs no pass: the emitted C++ destroys
///     every local at scope exit itself.
///
///     Done so far: the moves. A MOVE value passed, initialized from,
///     assigned or returned is moved (Doc: Ownership, Function Parameters),
///     and Kairo has no std::move to say so; C++ copies an lvalue unless it
///     is cast, and the copy constructor of a MOVE record is deleted. Each
///     such site MoveCheck recorded (SemaContext::move_sites) becomes
///
///       count_words(name)   ->   count_words(name as T&&)
///
///     which EmitIR spells static_cast<T&&>(name). A transfer in a generic
///     body that moves only where its instance cannot copy the value
///     (SemaContext::instance_move_sites) gets the same cast, marked
///     TypeCastExpr::instance_move, which EmitIR spells with a helper that
///     moves at such an instance and copies at every other. MoveCheck is the one
///     place that decides it, alongside use-after-move, so what C++ moves
///     and what the checker counts as moved cannot drift apart. A COPY value
///     needs nothing here: C++ copies it through the record's own copy
///     constructor.
///
///     An argument that may hand its storage to the by-value parameter it
///     is passed to (SemaContext::hand_sites) carries that parameter on its
///     cast (TypeCastExpr::hand); a prvalue, which needs no move, is
///     wrapped in a cast to its own type for it.
///
///     `__builtin_construct_at<T>(ptr, move(x))` is one transfer into the
///     object (SemaContext::forward_sites): the `move` call goes, and `x`
///     reaches the constructor as `x as T&&`. So is `move(x)` of a local
///     given to a C++ `T&&` parameter: the callee takes `x`, or leaves it
///     to the destructor the local keeps. Where the instance picks the
///     callee, the cast names it (_forwarded_to) and the instance decides.
///
///   Phase: LOWER, after FieldInitLowering and before every pass that
///   rebuilds an expression, so each recorded node is still the one
///   MoveCheck saw.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::ExprFacts::{
    callee_expr_decl,
    strip_parens,
}
import AST::Node::Base::{
    Decl,
    Expr,
}
import AST::Node::CanonicalNodes::canon_unqual
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
}
import AST::Node::Declarations::FunctionDecl
import AST::Node::Expressions::{
    CallExpr,
    CastMode,
    TypeCastExpr,
}
import AST::Node::PrimaryExpressions::ChainExpr
import AST::Node::Types::InferredType
import AST::Visitor::ASTWriter::ASTWriter
import Sema::Check::EffectPropagation::panic_call_receiver
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr

pub class CopyMoveLowering derives ASTWriter<CopyMoveLowering> {
    pub var  sc:    *SemaContext
    priv var synth: LowerSynth

    fn CopyMoveLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.synth = LowerSynth(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::CopyMove)
        if self.sc->tu == &null {
            return
        }

        if self.sc->move_sites.empty()
            && self.sc->instance_move_sites.empty()
            && self.sc->hand_sites.empty()
            && self.sc->forward_sites.empty()
            && self.sc->forward_takers.empty() {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<CopyMoveLowering>::run(self, run_tu)
    }

    /// Membership is read off the node as it arrives: the children's own
    /// rewrite may hand back a new one.
    fn transform_expr(self, en: *Expr?) -> *Expr? {
        if en == null {
            return null
        }

        var e: *Expr = en

        var fwd  = self.sc->forward_sites.count(e as usize as u64) != 0
        var site = self.sc->move_sites.count(e as usize as u64) != 0
        var some = self.sc->instance_move_sites.count(e as usize as u64) != 0
        var kept        = self.sc->kept_move_sites.count(e as usize as u64) != 0
        var hand        = self.sc->hand_sites.find(e as usize as u64)
        var to:  *Decl? = null
        if hand != self.sc->hand_sites.end() {
            to = unsafe ((hand->second as unsafe *Decl) as *Decl?)
        }

        var taker = self.sc->forward_takers.find(e as usize as u64)
        var taken_by: *CallExpr? = null
        if taker != self.sc->forward_takers.end() {
            taken_by = unsafe ((taker->second as unsafe *CallExpr) as *CallExpr?)
        }

        var *out? = ASTWriter<CopyMoveLowering>::transform_expr(self, e)
        if out == &null {
            return out
        }

        if taken_by != &null {
            return self._forwarded_to(unwrap!(out), unwrap!(taken_by))
        }

        if fwd {
            return self._forwarded(unwrap!(out))
        }

        if out->type_ == &null {
            return self._untyped_instance_move(unwrap!(out), some && !site)
        }

        // A prvalue argument that may hand its storage over: a cast to its
        // own type carries the parameter to EmitIR (TypeCastExpr::hand).
        if !site && !some {
            if to == &null || out->value_category != Expr::ValueCategory::RValue {
                return out
            }

            var *h = self.synth.cast_to(
                out->range,
                out,
                canon_unqual(out->type_),
                CastMode::Default,
            )

            cast<TypeCastExpr>(h)->hand = to
            return h
        }

        var *c = self.synth.cast_to(
            out->range,
            out,
            self.sc->types->cxx_rref(canon_unqual(out->type_)),
            CastMode::Default,
        )

        c->value_category                    = Expr::ValueCategory::XValue
        cast<TypeCastExpr>(c)->instance_move = some && !site
        cast<TypeCastExpr>(c)->hand          = to
        cast<TypeCastExpr>(c)->kept          = kept
        var dis = self.sc->disarm_sites.find(e as usize as u64)
        if dis != self.sc->disarm_sites.end() {
            cast<TypeCastExpr>(c)->disarms = unsafe ((dis->second as unsafe *Decl) as *Decl?)
        }

        return c
    }

    /// A `move(x)` `__builtin_construct_at` builds its object from, or a
    /// C++ `T&&` parameter binds (SemaContext::forward_sites): `x` as the
    /// xvalue the `@move` parameter binds, so the constructor moves from
    /// `x` itself; the call's result would be a temporary moved again and
    /// destroyed. An `x` that is no lvalue (a move's cast, a prvalue) goes
    /// as it is.
    priv fn _forwarded(self, out: *Expr) -> *Expr {
        var *c? = dyn_cast<CallExpr>(out)
        if c == &null
            || out->type_ == &null
            || is_null_addr(unwrap!(c)->callee)
            || unwrap!(c)->args.size() != 1
            || is_null_addr(unwrap!(c)->args[0]) {
            return out
        }

        // the site sets are keyed by address: a node a pass between MoveCheck
        // and here freed and reused must not lose its call
        var tu  = TypeUtil(self.sc)
        var *f? = dyn_cast_if_present<FunctionDecl>(callee_expr_decl(unwrap!(c)->callee))
        if f == &null || !tu.is_builtin_move(unwrap!(f)) {
            return out
        }

        var *x = unwrap!(c)->args[0]
        if !x->is_lvalue() {
            return x
        }

        var *m = self.synth.cast_to(
            x->range,
            x,
            self.sc->types->cxx_rref(canon_unqual(out->type_)),
            CastMode::Default,
        )

        m->value_category = Expr::ValueCategory::XValue
        return m
    }

    /// A `move(x)` that is the one argument of `call`, a member call whose
    /// C++ overload the instance picks (SemaContext::forward_takers): the
    /// cast _forwarded makes, marked with the member (TypeCastExpr::taker).
    priv fn _forwarded_to(self, out: *Expr, call: *CallExpr) -> *Expr {
        var *ch? = dyn_cast_if_present<ChainExpr>(strip_parens(call->callee))
        var *c?  = dyn_cast<TypeCastExpr>(self._forwarded(out))
        if ch == &null || c == &null || c->instance_move || c->disarms != &null {
            return out
        }

        var tu = TypeUtil(self.sc)
        c->taker    = ch->steps.get(ch->steps.size() - 1)
        c->taker_of = canon_unqual(panic_call_receiver(&tu, call, &null))
        c->kept     = true
        return unwrap!(c)
    }

    /// An instance move of a name Sema could not type (MoveCheck::
    /// _untyped_transfer): the cast keeps the operand's unknown type, and
    /// its target has no canonical, as nothing spells it; EmitIR's helper
    /// deduces the instance's type from the operand.
    priv fn _untyped_instance_move(self, out: *Expr, some: bool) -> *Expr {
        if !some || !out->is_instantiation_dependent() {
            return out
        }

        var *c = self.synth.cast_to(
            out->range,
            out,
            InferredType::create(self.ctx, out->range, 0),
            CastMode::Default,
        )

        c->type_          = &null
        c->value_category = Expr::ValueCategory::XValue
        c->expr_flags.set(Expr::ExprFlags::IsInstantiationDependent)
        cast<TypeCastExpr>(c)->instance_move = true
        return c
    }
}
