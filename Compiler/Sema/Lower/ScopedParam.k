/// --- The Kairo Project ---------------------- Sema/Lower/ScopedParam.k --- ///
///
/// A by-value parameter of a function that opens an allocator scope for its
/// body goes out of the body's scope before the allocator's scope closes.
///
///   \detail
///     The caller destroys a by-value parameter once the call returns, which
///     is after the scope the function's own `@allocator` opened
///     has closed. A parameter that grew inside that scope holds blocks the
///     allocator may have taken back by then, and destroying it reads them.
///     So each such parameter is moved into a local made right after the
///     guards, and the body names the local:
///
///       @allocator(A)
///       fn f(v: [i32]) { v.push(1) }
///     ->
///       fn f(v: [i32]) {
///           var g  = __builtin_set_scoped_allocator<A>()
///           var v' = v as [i32]&&
///           v'.push(1)
///       }
///
///     The local is destroyed before the guard, so its blocks are freed with
///     the scope still open; the parameter is moved-from by then and the
///     caller's destroy of it frees nothing. A value the body moves on
///     (returned, stored, passed by value) leaves the local moved-from, as
///     it would the parameter.
///
///   \par Which parameters
///     A plain by-value parameter, not `const`, `self`, a pack or a C++
///     reference, whose type owns memory (ArenaEscapeCheck's owns_memory), of
///     a function whose body starts with the guards of `@allocator`
///     (SemaContext::scoped_lead): the function's own, and an object's arena
///     for a method of a record that has one. A parameter whose type depends
///     on a generic parameter is moved too: lowering sees the generic body
///     once, before any instance names a type, and the backend instantiates
///     it, so what the type owns is not known here. For an instance whose
///     type owns nothing the move is a copy, which the optimizer removes.
///     Left alone: a generator (a `yield` under the scope is SC367E, so none
///     has the guards), a constructor CtorInitLowering split, and a transfer
///     constructor, whose parameter is the object moved from and belongs to
///     its owner. A scope opened for a block (`@allocator` on a
///     statement) does not end the parameter's life, and SC368E reports what
///     the parameter grows in it.
///
///   \par Names
///     The local has a name of its own and every reference in the body is
///     renamed to it (DeclRemap), a closure's capture of the parameter
///     included, so the parameter keeps its name and its place in the
///     signature.
///
///   Phase: LOWER, right after CtorInitLowering (a constructor's cut counts
///   the statements as checked) and before CopyMoveLowering, which casts the
///   move recorded here (SemaContext::move_sites) to `T&&`.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::DeclFacts::peel_ref
import AST::Node::Base::{
    Decl,
    Stmt,
}
import AST::Node::Declarations::{
    FnBodyKind,
    FunctionDecl,
    ParamDecl,
    TransferKind,
}
import AST::Node::Statements::DeclStmt
import AST::ParamMode::ParamMode
import AST::Visitor::ASTWriter::{
    ASTWriter,
    ListBuilder,
}
import Sema::Check::ArenaEscape::owns_memory
import Sema::Expand::ScopedAllocator::ScopedAllocatorExpand
import Sema::Lower::FnForward::{
    DeclRemap,
    FnForward,
}
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::TypeUtil

pub class ScopedParamLowering derives ASTWriter<ScopedParamLowering> {
    pub var  sc:    *SemaContext
    priv var tu:    TypeUtil
    priv var synth: LowerSynth
    priv var fwd:   FnForward

    fn ScopedParamLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.tu    = TypeUtil(sc)
        self.synth = LowerSynth(sc)
        self.fwd   = FnForward(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::ScopedParam)
        if self.sc->tu == &null || self.sc->scoped_lead.empty() {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<ScopedParamLowering>::run(self, run_tu)
    }

    fn transform_function_decl(self, n: *FunctionDecl) -> [*Decl] {
        var out = ASTWriter<ScopedParamLowering>::transform_function_decl(
            self,
            n,
        )

        self._end_with_body(n)
        return out
    }

    /// The parameters of `n` that die before its scope closes, moved into
    /// locals after the guards that open the scope.
    priv fn _end_with_body(self, n: *FunctionDecl) {
        if n->body_kind != FnBodyKind::Block
            || n->body_block == &null
            || n->is_generator
            || n->ci_split != 0
            || n->transfer != TransferKind::NotTransfer {
            return
        }

        var *body = unwrap!(n->body_block)
        var from  = ScopedAllocatorExpand::lead_base_inits(self.sc, body)
        var to    = ScopedAllocatorExpand::lead_guards_end(self.sc, body, from)
        if to == from {
            return
        }

        var rm = DeclRemap(self.ctx)
        rm.rename = true
        var moved: [*Stmt]
        for var i: usize = 0; i < n->params.size(); ++i {
            var *p = n->params[i]
            if !self._owns_by_value(p) {
                continue
            }

            var *use = self.fwd.param_use(p, p->range)
            self.sc->move_sites.insert(use as usize as u64)
            var *vd = self.synth.local(p->range, "early", p->type_, use)
            moved.push(DeclStmt::create(self.ctx, p->range, vd))
            rm.from.push(p)
            rm.to.push(vd)
        }

        if moved.size() == 0 {
            return
        }

        var b = ListBuilder<*Stmt>(self.ctx)
        for var k: usize = 0; k < to; ++k {
            b.push(body->body[k])
        }

        for var k: usize = 0; k < moved.size(); ++k {
            b.push(moved[k])
        }

        for var k: usize = to; k < body->body.size(); ++k {
            rm.remap(body->body[k])
            b.push(body->body[k])
        }

        b.freeze_into(&body->body)
    }

    /// `p` is a by-value parameter of a type that owns memory, which the
    /// body can move and grow.
    priv fn _owns_by_value(self, p: *ParamDecl) -> bool {
        if p->is_self || p->is_pack || p->unname || p->is_const || p->mode != ParamMode::Value {
            return false
        }

        var *t? = self.tu.param_value_type(p)
        if t == &null || peel_ref(t) != t || t->canonical == &null {
            return false
        }

        return unwrap!(t->canonical)->is_dependent() || owns_memory(self.sc, &self.tu, t)
    }
}
