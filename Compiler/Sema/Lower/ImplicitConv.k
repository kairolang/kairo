/// --- The Kairo Project -------------------- Sema/Lower/ImplicitConv.k --- ///
///
/// An implicit conversion through an extension's `@implicit op as`
/// becomes the cast it stands for.
///
///   \detail
///       extend string { @implicit fn op as (const self) -> Path { ... } }
///       open(s)          ->  open(s as Path)
///       var p: Path = s  ->  var p: Path = s as Path
///
///     A member's `@implicit op as` is a C++ conversion function, which C++
///     applies at the site by itself. It is written out all the same in an
///     initializer that other files read (_shared), and on a temporary: what
///     it returns can point into the temporary (`[T]` to `[const T;]`), and
///     SequenceLowering keeps the object of a call it sees until the
///     statement ends. An extension's is a static member of its scope struct,
///     which C++ never looks up, so the call has to be in the tree. X
///     recorded where one was accepted and what it converts to
///     (SemaContext::implicit_convs / implicit_conv_targets); this pass
///     wraps each such expression in the TypeCastExpr an explicit `as` would
///     have been, and OperatorLowering and ExtensionLowering turn that into
///     the call, as they do for a written cast.
///
///     A fixed array's member, and an operator, that its slice view
///     declares (Compiler/Spec/MemberLookup.md#fixed-arrays) is reached the
///     same way, through the view: the receiver becomes the
///     ImplicitBoundaryCastExpr `var s: [T;] = a` converts with, a view over
///     the array's own storage. `a.size()` and `a.is_empty()` on one are
///     its extent, and are written as the constant. In a chain with a
///     `?.` / `?->` the cast, the view and the constant wait for
///     CoalesceLowering, which writes them in the then-arm, past the null
///     test (through_hop, extent_literal).
///
///   Phase: LOWER, first: the record is keyed by the expression node, and
///   every later lowering may replace nodes.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Types.hh"
ffi "c++" import "llvm/ADT/DenseMap.h"

import AST::DeclFacts::decl_extension_of
import AST::ExprFacts::strip_parens
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa_and_present,
}
import AST::Node::Declarations::{
    FieldDecl,
    FunctionDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    CallExpr,
    CastMode,
    ImplicitBoundaryCastExpr,
    TypeCastExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    StringLiteralExpr,
}
import AST::Node::Types::PointerType
import AST::Visitor::ASTWriter::{
    ASTWriter,
    ListBuilder,
}
import Location::SourceRange::SourceRange
import Sema::Check::ConstEval::{
    ArrayExtentCall,
    ConstEval,
}
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}

pub class ImplicitConvLowering derives ASTWriter<ImplicitConvLowering> {
    pub var  sc:    *SemaContext
    priv var synth: LowerSynth
    /// Inside an initializer that other files read too: a field's, which runs
    /// where the record is built, or a `thread` variable's, which runs at its
    /// first use. FnPurityCheck judges both there, from the tree alone, since
    /// the record of the conversion is this file's: a member's is written out
    /// as well.
    priv var _shared: bool = false

    fn ImplicitConvLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.synth = LowerSynth(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::ImplicitConv)
        if self.sc->tu == &null
            || self.sc->implicit_conv_targets.empty() && self.sc->conversion_hops == 0 {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<ImplicitConvLowering>::run(self, run_tu)
    }

    pub fn transform_field_decl(self, n: *FieldDecl) -> [*Decl] {
        var outer = self._shared
        self._shared = true
        var out = ASTWriter<ImplicitConvLowering>::transform_field_decl(self, n)
        self._shared = outer
        return out
    }

    pub fn transform_variable_decl(self, n: *VariableDecl) -> [*Decl] {
        var outer = self._shared
        self._shared = outer || n->is_thread
        var out = ASTWriter<ImplicitConvLowering>::transform_variable_decl(
            self,
            n,
        )

        self._shared = outer
        return out
    }

    /// `b.windows(2)`, its last step a member of what `b` converts to
    /// (ChainExpr::Step::hop_conv): the chain before the step becomes the
    /// operand of the cast, and the step is read from the cast.
    ///
    ///     b.windows       ->  (b as View<T>).windows
    ///     a.b.windows     ->  (a.b as View<T>).windows
    ///     p->windows      ->  (*p as View<T>).windows
    ///
    /// Written for a member's `op as` as well as an extension's: C++ applies
    /// a conversion function to an argument, never to the object of a
    /// member access.
    pub fn transform_chain_expr(self, n: *ChainExpr) -> *Expr {
        var *out = ASTWriter<ImplicitConvLowering>::transform_chain_expr(
            self,
            n,
        )

        if n->is_poisoned() || n->steps.size() == 0 {
            return out
        }

        var *mark = n->steps.get(n->steps.size() - 1)
        if mark->hop_type == &null {
            return out
        }

        // In a chain with a `?.` / `?->` the cast or view is
        // CoalesceLowering's to write, in its then-arm: here the receiver
        // still holds the `?` steps, and a cast of it would be one of the
        // nullable, which the null test has not split off yet.
        if n->has_optional_chaining() {
            return out
        }

        return self.through_hop(n)
    }

    /// `n`, whose last step is read from what its receiver converts to or
    /// from a fixed array's slice view (ChainExpr::Step::hop_type), with
    /// that step read from the cast or the view; every separator before
    /// it is a plain one. CoalesceLowering calls it for the then-arm of a
    /// `?.` / `?->` chain.
    pub fn through_hop(self, n: *ChainExpr) -> *Expr {
        var k      = n->steps.size() - 1
        var *mark  = n->steps.get(k)
        var *recv? = self.synth.chain_receiver(n)
        if recv == &null || recv->type_ == &null {
            kairo::std::ice_fail(
                "ImplicitConvLowering: a member reached through a conversion has an untyped receiver; MemberTyping types every step before it",
            )
        }

        if mark->access_kind == ChainExpr::AccessKind::Arrow {
            var *pt? = dyn_cast_if_present<PointerType>(
                canon_unqual(recv->type_),
            )

            if pt == &null {
                kairo::std::ice_fail(
                    "ImplicitConvLowering: `->` into a member reached through a conversion on a non-pointer; ChainBinding admits the step for a pointer only",
                )
            }

            recv = self.synth.deref(recv->range, recv, pt->pointee)
        }

        var *to?        = mark->hop_type
        var c:   *Expr? = null
        if mark->hop_conv == &null {
            // A fixed array's member is its slice view's: the view over the
            // array's own storage, as `var s: [T;] = a` builds it.
            c = self._array_view(recv, to)
        } else {
            var *tc = TypeCastExpr::create(
                self.ctx,
                recv->range,
                recv,
                to,
                false,
                CastMode::Default,
            )

            tc->type_          = to
            tc->value_category = Expr::ValueCategory::RValue
            tc->resolved_op    = cast<FunctionDecl>(unwrap!(mark->hop_conv))
            c = tc
        }

        var step = *mark
        step.hop_conv    = &null
        step.hop_type    = &null
        step.access_kind = ChainExpr::AccessKind::Dot
        var *rest = ChainExpr::create(self.ctx, n->range, c)

        var rsteps = ListBuilder<ChainExpr::Step>(self.ctx)
        rsteps.push(step)
        rsteps.freeze_into(&rest->steps)
        rest->variant_decl = n->variant_decl
        var *re = rest
        re->adopt_sema(n)
        return re
    }

    /// `a.size()` / `a.is_empty()` on a fixed array is its extent
    /// (ConstEval::array_extent_call): written as the constant, so neither
    /// the view nor the call is emitted, and an eval context that reads it
    /// is a C++ constant expression.
    pub fn transform_call_expr(self, n: *CallExpr) -> *Expr {
        var *lit? = self.extent_literal(n)
        if lit != &null {
            return unwrap!(lit)
        }

        return ASTWriter<ImplicitConvLowering>::transform_call_expr(self, n)
    }

    /// The constant `n` is when it is `a.size()` / `a.is_empty()` on a
    /// fixed array; null for any other call. CoalesceLowering asks it of
    /// the then-arm of `p?->size()`.
    pub fn extent_literal(self, n: *CallExpr) -> *Expr? {
        var extent: u64 = 0
        var which       = ConstEval(self.sc).array_extent_call(n, &extent)

        if which == ArrayExtentCall::Size {
            return self.synth.int_literal(n->range, extent, BuiltinKind::USize)
        }

        if which == ArrayExtentCall::IsEmpty {
            return self.synth.bool_literal(n->range, extent == (0 as u64))
        }

        return &null
    }

    /// `[T; N]` `recv` viewed as the slice `view`, a value over its
    /// storage (Conversion::array_views_as); EmitIR spells it.
    priv fn _array_view(self, recv: *Expr, view: *Type?) -> *Expr {
        var *c = ImplicitBoundaryCastExpr::create(
            self.ctx,
            recv->range,
            recv,
            unwrap!(recv->type_),
            unwrap!(view),
        )

        c->type_          = view
        c->value_category = Expr::ValueCategory::RValue
        return c
    }

    /// `e` makes an object of its own. A string literal's bytes are static,
    /// and C++ converts it to a pointer without one.
    priv fn _temporary(self, e: *Expr) -> bool {
        return !e->is_lvalue() && !isa_and_present<StringLiteralExpr>(strip_parens(e))
    }

    pub fn transform_expr(self, e: *Expr?) -> *Expr? {
        var *out? = ASTWriter<ImplicitConvLowering>::transform_expr(self, e)

        if e == &null || out == &null {
            return out
        }

        var key = e as usize as u64
        // An operator's fixed-array operand, viewed (OperatorTyping's
        // resolve_user_op). Erased once written: a later walk over this
        // node must not view it again.
        var av = self.sc->array_view_operands.find(key)
        if av != self.sc->array_view_operands.end() {
            var *view = av->second
            self.sc->array_view_operands.erase(key)
            return self._array_view(out, view)
        }

        var tt = self.sc->implicit_conv_targets.find(key)
        if tt == self.sc->implicit_conv_targets.end() {
            return out
        }

        var conv: *FunctionDecl? = self.sc->implicit_conv_of(e)
        if conv == &null {
            return out
        }

        if decl_extension_of(conv) == &null
            && !self._shared
            && self.sc->hop_operands.count(key) == 0
            && !self._temporary(out) {
            return out
        }

        var *to = tt->second
        var *c = TypeCastExpr::create(
            self.ctx,
            out->range,
            out,
            to,
            false,
            CastMode::Default,
        )

        c->type_          = to
        c->value_category = Expr::ValueCategory::RValue
        c->resolved_op    = conv
        var it = self.sc->implicit_conv_instances.find(key)
        if it != self.sc->implicit_conv_instances.end() {
            c->op_instance = it->second
        }

        // One cast per accepted conversion: a later walk over this node
        // must not wrap it again.
        self.sc->implicit_conv_targets.erase(key)
        return c
    }
}
