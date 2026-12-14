/// --- The Kairo Project ------------------- Sema/Lower/WhereDispatch.k --- ///
///
/// Fold each `where` dispatch group into one function that tests
/// the guards and calls the matching candidate.
///
///   \detail
///       fn categorize(x: i32) -> string where x > 100 { return "high" }
///       fn categorize(x: i32) -> string where x > 0   { return "positive" }
///       fn categorize(x: i32) -> string               { return "non-positive" }
///     ->
///       fn categorize(x: i32) -> string {
///           if x > 100 { return __kairo_where_categorize_0(x) }
///           if x > 0   { return __kairo_where_categorize_1(x) }
///           return __kairo_where_categorize_2(x)
///       }
///       priv fn __kairo_where_categorize_0(x: i32) -> string { return "high" }
///       priv fn __kairo_where_categorize_1(x: i32) -> string { return "positive" }
///       priv fn __kairo_where_categorize_2(x: i32) -> string { return "non-positive" }
///
///     Kairo declares the candidates separately; C++ sees ONE function with
///     the public name and the shared signature, so a C++ caller (a kcc
///     header, InterfaceEmitter) uses it like any other. The candidates are
///     `priv`: in the entry TU that puts them in the file's unnamed
///     namespace (Speller::is_anon), and a module header leaves them out.
///     A method group's candidates are private members.
///
///   \par Identity
///     The group's lead (FunctionDecl::where_lead, its first-declared
///     member) IS the dispatcher: OverloadResolution bound every call to
///     it, here and in every importing TU, so no call site changes. Each
///     member, the lead included, hands its parameters and body to a fresh
///     candidate FunctionDecl (`__kairo_where_<name>_<k>`, k its position in
///     source order, LowerTargets::where_candidate): a body's references
///     already name those parameters, so nothing in a body is rewritten.
///     The lead takes fresh parameters; each guard moves into the
///     dispatcher and is the one thing retargeted, from its member's
///     parameters to the lead's new ones, by position (`self` included).
///     A non-lead member leaves the tree; its candidate takes its place.
///
///   \par Order and evaluation
///     WhereGuardCheck filed each group in dispatch order: the guarded
///     members as declared, then the fallback. Each guard is an `if` that
///     returns, so it is evaluated at most once, in order, and only until
///     one holds. A group whose guards were proven to cover every value has
///     no fallback; its last guarded member is called untested.
///
///   \par Forwarding
///     FnForward mints the candidates and writes the calls: each parameter
///     is passed once, on the one path taken, as its mode says.
///
///   \par Generic groups (Compiler/Spec/Generics.md#where-groups-on-generic-functions)
///     Members equal up to their generic parameters' names (RedeclMerge
///     _alpha_same) fold the same way: each candidate is a template over
///     its member's parameters, the dispatcher is the lead's template, and
///     each guard is an ordinary `if` in it, a runtime test even when it
///     reads only the parameters' types (`sizeof T > 8`). Under D0 every
///     candidate is well-formed for every argument its (shared) bounds
///     admit, so testing a per-instance constant at run time is correct,
///     and clang folds it; no `if constexpr`, no prediction to pin. A free
///     dispatcher writes its own parameters as each candidate's arguments
///     (`return __kairo_where_f_0<T, N>(n)`), so a type parameter only the
///     return type mentions, and a value parameter, need no deduction.
///
///   Phase: LOWER, right after ExprBodyDesugar (so every candidate's body
///   is a block, and the dispatcher is a block for every pass after it)
///   and before CopyMoveLowering (which reads the move sites recorded
///   here). Every pass after it meets ordinary functions; the guards are
///   ordinary `if` conditions.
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
ffi "c++" import "vector"
ffi "c++" import "llvm/ADT/DenseMap.h"

import AST::ASTSupport::FrozenList
import AST::Context::ASTContext::ASTContext
import AST::LangItems::LowerTargets
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
}
import AST::Node::Declarations::{
    FnBodyKind,
    FunctionDecl,
    ParamDecl,
}
import AST::Node::Statements::{
    CompoundStmt,
    ConditionalStmt,
}
import AST::Visitor::ASTWriter::ASTWriter
import Location::SourceRange::SourceRange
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

pub class WhereDispatchLowering derives ASTWriter<WhereDispatchLowering> {
    pub var  sc:    *SemaContext
    priv var tu:    TypeUtil
    priv var synth: LowerSynth
    priv var fwd:   FnForward

    // Every member already given its candidate, and that candidate:
    // parallel. A member is reached once per list that holds it (a method
    // in a visibility group is in two), and each reach answers the same.
    priv var _cand: llvm::DenseMap<*FunctionDecl, *FunctionDecl> ///< member -> its candidate.

    fn WhereDispatchLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.tu    = TypeUtil(sc)
        self.synth = LowerSynth(sc)
        self.fwd   = FnForward(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::WhereDispatch)
        if self.sc->tu == &null {
            return
        }

        if self.sc->where_groups.size() == 0 {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<WhereDispatchLowering>::run(self, run_tu)
        for var i: usize = 0; i < self.sc->where_groups.size(); ++i {
            if self._cand_of(self.sc->where_groups[i]) == &null {
                kairo::std::ice_fail(
                    "WhereDispatchLowering: a where group member was never visited",
                )
            }
        }
    }

    fn transform_function_decl(self, n: *FunctionDecl) -> [*Decl] {
        // Children first: a body may hold a block-scope group of its own.
        var out = ASTWriter<WhereDispatchLowering>::transform_function_decl(
            self,
            n,
        )

        if n->where_lead == &null || n->is_poisoned() {
            return out
        }

        if !self._filed(n) {
            return out
        }

        var *lead? = n->where_lead
        if self._cand_of(lead) == &null {
            self._fold(unwrap!(lead))
        }

        var res: [*Decl]
        if n == lead {
            res.push(unwrap!(lead))
        }

        res.push(unwrap!(self._cand_of(n)))
        return res
    }

    priv fn _filed(self, f: *FunctionDecl) -> bool {
        for var i: usize = 0; i < self.sc->where_groups.size(); ++i {
            if self.sc->where_groups[i] == f {
                return true
            }
        }

        return false
    }

    priv fn _cand_of(self, f: *FunctionDecl?) -> *FunctionDecl? {
        if f == null {
            return null
        }

        var key: *FunctionDecl = f
        var it = self._cand.find(unsafe (key as unsafe *FunctionDecl))
        return if (it != self._cand.end()) => (it->second) else => &null
    }

    /// # one group

    /// Mint every member's candidate, then make `lead` the dispatcher.
    priv fn _fold(self, lead: *FunctionDecl) {
        var order: [*FunctionDecl] // dispatch order (WhereGuardCheck)
        for var i: usize = 0; i < self.sc->where_groups.size(); ++i {
            var *m = self.sc->where_groups[i]
            if m->where_lead == lead {
                order.push(m)
            }
        }

        if order.size() == 0 {
            kairo::std::ice_fail(
                "WhereDispatchLowering: a lead with no filed group",
            )
        }

        var name = self.tu.decl_name(lead)
        // No filter: a candidate takes every parameter.
        var every: [bool]
        // The guards, and the parameters each was written against, before
        // the candidates take the parameters away.
        var guards: [*Expr?]
        var olds:   [FrozenList<*ParamDecl>]
        for var i: usize = 0; i < order.size(); ++i {
            var *m = order[i]
            guards.push(m->where_clause)
            m->where_clause = &null // moved: one node, one parent.
            olds.push(m->params)
            var k = self._source_rank(m, order)
            // A generic member's candidate keeps the member's visibility:
            // wherever the dispatcher's template is instantiated, a module
            // header included, the candidate must be declared
            // (Compiler/Spec/Generics.md#where-groups-on-generic-functions).
            var vis = if (m->generic_params.size() > 0) => (m->visibility)
                      else => VisibilityKind::Private
            var *c = self.fwd.mint(
                m,
                self.synth.ident(
                    m->range,
                    LowerTargets::where_candidate(name, k),
                ),
                vis,
                every,
            )

            self._cand.try_emplace(m, c)
        }

        // The lead's own parameters went to its candidate; the dispatcher
        // gets fresh ones of the same shape.
        self.fwd.fresh_params(lead, every)

        var at    = lead->range
        var *body = CompoundStmt::create(self.ctx, at)
        var stmts = self.list_builder<*Stmt>()
        for var i: usize = 0; i < order.size(); ++i {
            var *m  = order[i]
            var *c? = self._cand_of(m)
            // The last is the fallback, or the guarded member the others
            // were proven to leave every remaining value for.
            var untested = i == order.size() - 1
            var fwd      = self.fwd.forward(lead, unwrap!(c), m->range, every)
            if untested {
                for var s: usize = 0; s < fwd.size(); ++s {
                    stmts.push(fwd[s])
                }

                continue
            }

            var *g     = self._retarget(unwrap!(guards[i]), olds[i], lead->params)
            var *then_ = CompoundStmt::create(self.ctx, g->range)
            var tb     = self.list_builder<*Stmt>()
            for var s: usize = 0; s < fwd.size(); ++s {
                tb.push(fwd[s])
            }

            tb.freeze_into(&then_->body)
            stmts.push(
                ConditionalStmt::create(self.ctx, g->range, g, then_, &null),
            )
        }

        stmts.freeze_into(&body->body)

        lead->body_kind          = FnBodyKind::Block
        lead->body_block         = body
        lead->body_expr          = &null
        lead->is_this_definition = true
    }

    /// `m`'s position among `order` in source order: the k of its name.
    /// Members one macro invocation made are all at that invocation; they
    /// rank in dispatch order among themselves, so no two members of a group
    /// share a k.
    priv fn _source_rank(self, m: *FunctionDecl, const order: [*FunctionDecl]) -> usize {
        var k:   usize = 0
        var seen       = false
        for var i: usize = 0; i < order.size(); ++i {
            var *o = (order)[i]
            if o == m {
                seen = true
                continue
            }

            if o->range.start.id < m->range.start.id
                || (o->range.start.id == m->range.start.id && !seen) {
                k += 1
            }
        }

        return k
    }

    /// `g` with its references to `from` moved to `to`, by position.
    priv fn _retarget(self,
                      g:          *Expr,
                      const from: FrozenList<*ParamDecl>,
                      const to:   FrozenList<*ParamDecl>) -> *Expr {
        var rm = DeclRemap(self.ctx)
        for var i: usize = 0; i < from.size() && i < to.size(); ++i {
            rm.from.push(((from)[i]))
            rm.to.push(((to)[i]))
        }

        return rm.run_on_expr(g)
    }
}
