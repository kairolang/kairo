/// --- The Kairo Project ----------------------- Sema/Lower/FnForward.k --- ///
///
/// One function made into a forwarder: its body, contract and
/// parameters handed to a minted function it then calls.
///
///   \detail
///     Two lowerings split a function this way, and a third moves a
///     function into another of its own (an unsafe constructor's backend
///     form, below). WhereDispatchLowering
///     gives each member of a `where` group its candidate and makes the
///     group's lead the dispatcher; ZstParamLowering gives a function with
///     an erased `void` parameter its twin, which takes every other
///     parameter, and makes the function a forwarder that calls it.
///
///       fn f(a: void, x: i32) -> i32 { return x }
///     ->
///       fn f(a: void, x': i32) -> i32 { return __kairo_erased_f_0(x') }
///       fn __kairo_erased_f_0(x: i32) -> i32 { var a: void = (); return x }
///
///     The minted function takes the original's own ParamDecls, so no
///     reference in the body, a closure's capture or a fact a check keyed
///     on a parameter changes. The original takes fresh ones of the same
///     shape, in the same positions: OverloadResolution bound every call to
///     it, here and in every importer, by index (`CallExpr::arg_map`), so
///     no call site changes.
///
///   \par An unsafe constructor beside a safe one
///     A safe and an unsafe constructor with the same parameters are one
///     constructor to the backend, which ranks a call by parameters alone
///     and gives a constructor no name of its own. The unsafe one
///     (FunctionDecl::unsafe_ctor_tag) gets a backend form taking one more
///     parameter, the unsafe tag, and holding its body:
///
///       fn Box(self, x: i32) unsafe { ... }
///     ->
///       fn Box(self, x: i32, __kairo_unsafe: __builtin_unsafe_t) unsafe { ... }
///
///     The form takes the constructor's place in its class; the constructor
///     stays in lookup with its parameters, so every TU types `unsafe
///     Box(1)` as written, and the call is then bound to the form with the
///     tag passed: `Box(1, __builtin_unsafe_t{})` (tag_call).
///
///   \par Forwarding
///     Each parameter is passed on as the lvalue it is, and what the
///     callee's parameter needs falls out of its mode: a `@move` or
///     by-value MOVE parameter moves (EmitIR casts an lvalue to a `@move`
///     parameter, and a by-value MOVE one is recorded in
///     SemaContext::move_sites for CopyMoveLowering, MoveCheck's channel),
///     `@inout` binds its `T&` as is, and a copyable value copies. Every
///     parameter is passed once.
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

import AST::Context::ASTContext::ASTContext
import AST::DeclFacts::{
    decl_is_ctor,
    decl_name_tok,
}
import AST::ExprFacts::{
    CalleeOpt,
    callee_decl,
    strip_parens,
}
import AST::LangItems::{
    LowerTargets,
    WellKnownType,
}
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::QUAL_CONST
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa_and_present,
}
import AST::Node::Declarations::{
    FnBodyKind,
    FunctionDecl,
    ParamDecl,
}
import AST::Node::Expressions::{
    CallExpr,
    ClosureExpr,
    NamedInitializerExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::{
    ExpressionStmt,
    ReturnStmt,
}
import AST::Node::Types::ChainType
import AST::ParamMode::ParamMode
import AST::Visitor::ASTWriter::{
    ASTWriter,
    ListBuilder,
}
import Location::SourceRange::SourceRange
import Sema::Check::ClassLifecycle::moves_on_pass
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Sema::Type::TypeUtil::TypeUtil
import Support::FlagSet::FlagSet
import Token::Token::Token

/// References to the i-th of `from` moved to the i-th of `to`, a closure's
/// capture of it too. In place; every other node is left as it is. `rename`:
/// a reference is spelled as `to` is named, for a target whose name is not
/// the original's.
pub class DeclRemap derives ASTWriter<DeclRemap> {
    pub var from:   [*Decl]
    pub var to:     [*Decl]
    pub var rename: bool    = false

    @copy fn DeclRemap(self, const other: Self) = delete
    @move fn DeclRemap(self, other: Self) = delete

    fn DeclRemap(self, ctx: *ASTContext) {
        self.ctx = ctx
    }

    /// The remap over `s`, in place.
    pub fn remap(self, s: *Stmt) {
        self.run_on_stmt(s)
    }

    fn transform_named_ident_expr(self, n: *NamedIdentExpr) -> *Expr {
        var *out = ASTWriter<DeclRemap>::transform_named_ident_expr(self, n)

        for var i: usize = 0; i < self.from.size(); ++i {
            if n->resolved_decl == self.from[i] {
                n->resolved_decl = self.to[i]
                if self.rename {
                    n->name = decl_name_tok(self.to[i])
                }

                break
            }
        }

        return out
    }

    fn transform_closure_expr(self, n: *ClosureExpr) -> *Expr {
        var *out = ASTWriter<DeclRemap>::transform_closure_expr(self, n)

        for var k: usize = 0; k < n->held.size(); ++k {
            var *h = n->held.get(k)
            for var i: usize = 0; i < self.from.size(); ++i {
                if h->decl == self.from[i] {
                    h->decl = self.to[i]
                    break
                }
            }
        }

        return out
    }
}

pub class FnForward {
    pub var  sc:    *SemaContext
    priv var ctx:   *ASTContext
    priv var tu:    TypeUtil
    priv var synth: LowerSynth

    fn FnForward(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.tu    = TypeUtil(sc)
        self.synth = LowerSynth(sc)
    }

    /// A function holding `m`'s body and contract under `name`, with `vis`,
    /// where `m` was declared, taking `m`'s parameters whose `keep` entry is
    /// true (every one when `keep` is empty). `m` keeps none of the body; the
    /// parameters taken are the caller's to replace on `m` (fresh_params).
    fn mint(self,
            m:          *FunctionDecl,
            name:       Token,
            vis:        VisibilityKind,
            const keep: [bool]) -> *FunctionDecl {
        var *c = self.shell(m, name, vis)
        var ps = ListBuilder<*ParamDecl>(self.ctx)
        for var i: usize = 0; i < m->params.size(); ++i {
            if keep.size() == 0 || keep[i] {
                ps.push(m->params[i]) // moved: the body names these.
            }
        }

        ps.freeze_into(&c->params)
        self.take_body(c, m)
        return c
    }

    /// A function under `name`, with `vis`, where `m` was declared, with
    /// `m`'s contract and no parameters or body yet.
    fn shell(self, m: *FunctionDecl, name: Token, vis: VisibilityKind) -> *FunctionDecl {
        var *c = FunctionDecl::create_synth(
            self.ctx,
            m->range,
            name,
            m->semantic_dc,
        )

        c->semantic_dc = m->semantic_dc
        c->lexical_dc  = m->lexical_dc
        c->visibility  = vis
        // A generic member's candidate is a template of its own: it takes
        // the member's parameter list and clause (shared with the lead's
        // dispatcher for the lead's candidate: the same names, the same
        // entities its parameter types already point at). A free
        // dispatcher calls it with the dispatcher's parameters written as
        // its arguments (_write_args), and a method's call through `self`
        // the same, on its `.` step (EmitIR spells them).
        if m->generic_params.size() > 0 {
            c->generic_params  = m->generic_params
            c->requires_clause = m->requires_clause
        }

        c->is_implicit = true
        c->abi         = m->abi         // a static method's candidates are static.
        c->modifiers   = m->modifiers
        c->return_type = m->return_type // shared, as every minted function's is.
        c->is_noreturn = m->is_noreturn
        c->no_unwind   = m->no_unwind
        // Its panic contract is the member's own (Compiler/Spec/Panic.md#crashes-are-not-panics): the set
        // EffectPropagation solved for this body, and the written one. The
        // dispatcher keeps the group (where_lead / where_group), whose set
        // is the union of these.
        c->panic_set   = m->panic_set
        c->panic_range = m->panic_range
        c->panic_eff   = m->panic_eff
        c->panic_state = m->panic_state
        return c
    }

    /// `m`'s body moved to `c`, which becomes the definition.
    fn take_body(self, c: *FunctionDecl, m: *FunctionDecl) {
        c->body_kind          = m->body_kind
        c->body_block         = m->body_block
        c->body_expr          = m->body_expr
        c->is_this_definition = true

        m->body_kind  = FnBodyKind::None
        m->body_block = &null
        m->body_expr  = &null
    }

    /// What CtorInitCheck wrote on constructor `m` about its body (the
    /// const-field cut, FunctionDecl::ci_split), moved to `c`, which takes
    /// the body. ZstParamLowering grows the cut by the locals it puts there.
    fn move_ctor_facts(self, c: *FunctionDecl, m: *FunctionDecl) {
        c->ci_split = m->ci_split
        c->ci_index = m->ci_index
        c->ci_slots = m->ci_slots
        c->ci_dense = m->ci_dense
        m->ci_split = 0
    }

    /// The hints about `m`'s body, on `c`, which takes it. `m` keeps no
    /// inlining or temperature hint: `@no_inline` would also contradict a
    /// forwarder's `always_inline`, which a forwarder sets itself.
    fn move_hints(self, c: *FunctionDecl, m: *FunctionDecl) {
        c->no_inline     = m->no_inline
        c->always_inline = m->always_inline
        c->hot_path      = m->hot_path
        c->cold_path     = m->cold_path
        c->is_pure       = m->is_pure
        c->is_const_fn   = m->is_const_fn
        m->no_inline     = false
        m->hot_path      = false
        m->cold_path     = false
    }

    /// # unsafe constructors (FunctionDecl::unsafe_ctor_tag)

    /// The backend form of tagged constructor `m`: `m` as declared, taking
    /// `m`'s own parameters and then the unsafe tag. Minted on first need
    /// with no body: a call in a TU lowered before `m`'s own (an import
    /// cycle) is bound to it there, and `m`'s own TU gives it the body
    /// (fill_tag_twin).
    fn tag_twin(self, m: *FunctionDecl) -> *FunctionDecl {
        if m->unsafe_pair != &null {
            return unwrap!(m->unsafe_pair)
        }

        var *c = self.shell(m, m->name, m->visibility)
        c->is_implicit = m->is_implicit // written by the user: its access as written.
        var ps = ListBuilder<*ParamDecl>(self.ctx)
        for var i: usize = 0; i < m->params.size(); ++i {
            ps.push(m->params[i]) // shared: the body names these, and lookup reads them on `m`.
        }

        var at = m->range
        var *tag = ParamDecl::create(
            self.ctx,
            at,
            self.synth.ident_for(m, at, LowerTargets::unsafe_tag_param()),
            self._tag_type(),
            m->params.size() as u32,
        )

        if m->params.size() > 0 {
            tag->semantic_dc = m->params[0]->semantic_dc
            tag->lexical_dc  = m->params[0]->lexical_dc
        }

        ps.push(tag)
        ps.freeze_into(&c->params)
        c->unsafe_pair = m
        m->unsafe_pair = c
        return c
    }

    /// Tagged constructor `m`'s body and what its checks wrote about it, on
    /// its backend form, which the caller puts in `m`'s place in the tree.
    /// `m` stays in lookup, as typed.
    fn fill_tag_twin(self, m: *FunctionDecl) -> *FunctionDecl {
        var *c = self.tag_twin(m)
        self.take_body(c, m)
        self.move_ctor_facts(c, m)
        self.move_hints(c, m)
        return c
    }

    /// `n`, when it calls a tagged constructor, bound to that constructor's
    /// backend form instead, the tag passed last: every pass after this one
    /// and the backend see an ordinary call of an ordinary constructor. A
    /// dependent call is left to the instance, which C++ binds to the safe
    /// one.
    fn tag_call(self, n: *CallExpr) {
        var *f? = dyn_cast_if_present<FunctionDecl>(
            callee_decl(n, FlagSet<CalleeOpt, u8>(CalleeOpt::CtorDecl)),
        )

        if f == &null || !unwrap!(f)->unsafe_ctor_tag || n->is_instantiation_dependent() {
            return
        }

        var fd: *Decl = unwrap!(f)
        var *c        = self.tag_twin(unwrap!(f))
        if n->ctor_decl == fd {
            n->ctor_decl = c
        } else {
            self._retarget_callee(n->callee, fd, c)
        }

        var used = n->args.size()
        var args = ListBuilder<*Expr>(self.ctx)
        for var i: usize = 0; i < used; ++i {
            args.push(n->args[i])
        }

        var *tag = NamedInitializerExpr::create(self.ctx, n->range, &null)
        tag->type_          = self._tag_type()
        tag->value_category = Expr::ValueCategory::RValue
        args.push(tag)
        args.freeze_into(&n->args)

        // parallel to the parameters: the tag's slot is the argument just added
        if n->arg_map.size() > 0 {
            var am = ListBuilder<i32>(self.ctx)
            for var i: usize = 0; i < n->arg_map.size(); ++i {
                am.push(n->arg_map[i])
            }

            am.push(used as i32)
            am.freeze_into(&n->arg_map)
        }
    }

    /// The name or the last `::` step a call names `from` by (a base
    /// initializer, `B::B(self, x)`), naming `to` instead.
    priv fn _retarget_callee(self, callee: *Expr?, from: *Decl, to: *FunctionDecl) {
        var *e? = strip_parens(callee)
        if isa_and_present<NamedIdentExpr>(e) {
            var *ni = cast<NamedIdentExpr>(unwrap!(e))
            if ni->resolved_decl == from {
                ni->resolved_decl = to
            }

            return
        }

        var *ch? = dyn_cast_if_present<ChainExpr>(e)
        if ch == &null || unwrap!(ch)->steps.size() == 0 {
            return
        }

        var *st = unwrap!(ch)->steps.get(unwrap!(ch)->steps.size() - 1)
        if st->resolved_decl == from {
            st->resolved_decl = to
        }

        if st->name != &null && unwrap!(st->name)->resolved_decl == from {
            unwrap!(st->name)->resolved_decl = to
        }
    }

    /// The unsafe tag's type. RedeclMerge tags no constructor without it.
    priv fn _tag_type(self) -> *Type? {
        var *d? = self.sc->well_known->get(WellKnownType::UnsafeTag)
        if d == &null {
            kairo::std::ice_fail(
                "FnForward: a tagged unsafe constructor, and no UnsafeTag lang item; RedeclMerge tags none without it",
            )
        }

        return self.sc->types->record(NameLookup::representative(d), &null)
    }

    /// `m`'s parameter list rebuilt: a fresh parameter shaped like each one
    /// whose `keep` entry is true (every one when `keep` is empty), the
    /// others left as they are. A default moves to the fresh parameter: the
    /// caller's typing reads it there, and the minted function is only ever
    /// called with every argument.
    fn fresh_params(self, m: *FunctionDecl, const keep: [bool]) {
        var ps = ListBuilder<*ParamDecl>(self.ctx)
        for var i: usize = 0; i < m->params.size(); ++i {
            var *p = m->params[i]
            if keep.size() == 0 || keep[i] {
                ps.push(self.clone_param(p))
                p->default_val   = &null
                p->default_thunk = &null
            } else {
                ps.push(p)
            }
        }

        ps.freeze_into(&m->params)
    }

    /// A parameter shaped like `p`: name, type, mode, receiver-ness,
    /// const-ness, position, default.
    fn clone_param(self, p: *ParamDecl) -> *ParamDecl {
        var unsafe *q = self.ctx->alloc<ParamDecl>()
        __builtin_copy(
            unsafe (q as unsafe *u8),
            unsafe (p as unsafe *const u8),
            sizeof(ParamDecl),
        )

        return unsafe (q as *ParamDecl)
    }

    /// The statements that call `c` with `from`'s parameters whose `keep`
    /// entry is true (every one when `keep` is empty) and leave:
    /// `return c(args)`, or `c(args); return` when there is no value. A
    /// constructor `c` is called by name on `self`, which must stay the
    /// first statement (LowerSynth::delegate_call).
    fn forward(self,
               from:       *FunctionDecl,
               c:          *FunctionDecl,
               at:         SourceRange,
               const keep: [bool]) -> [*Stmt] {
        var args         = ListBuilder<*Expr>(self.ctx)
        var recv: *Expr? = null
        var ctor         = decl_is_ctor(c, self.ctx)
        for var i: usize = 0; i < from->params.size(); ++i {
            if keep.size() != 0 && !keep[i] {
                continue
            }

            var *p   = from->params[i]
            var *use = self.param_use(p, at)
            if p->is_self && !ctor {
                recv = use
                continue
            }

            if !p->is_self
                && p->mode == ParamMode::Value
                && moves_on_pass(self.sc, self.tu.param_value_type(p)) {
                self.sc->move_sites.insert(use as usize as u64)
            }

            args.push(use)
        }

        var *rt?         = self.synth.result_type(c)
        var call: *Expr? = null
        if ctor {
            call = self.synth.delegate_call(at, c, &args)
        } else if recv != &null {
            call = self.synth.member_call(at, recv, c, &args, rt)
        } else {
            call = self.synth.free_call(at, c, &args, rt)
        }

        if c->generic_params.size() > 0 {
            self._write_args(from, call)
        }

        var out: [*Stmt]
        if self.tu.is_void(rt) || self.tu.is_never(rt) {
            out.push(ExpressionStmt::create(self.ctx, at, call))
            out.push(ReturnStmt::create(self.ctx, at, &null))
        } else {
            out.push(ReturnStmt::create(self.ctx, at, call))
        }

        return out
    }

    /// The candidate's generic arguments written on `call`'s callee: the
    /// dispatcher's own parameters, in order (`__kairo_where_f_1<T, N>(n)`
    /// inside `template <class T, int N> f`). The call has no instance, so
    /// EmitIR spells these as written (_written_args_str), and nothing is
    /// left for C++ to deduce: a type parameter no parameter's type
    /// mentions, and a value parameter, forward as they are. The members
    /// share the lead's parameter names (WhereGuardCheck), so the lead's
    /// spell the candidate's too. A method's candidate call (`self.m_1<T>()`)
    /// carries them on its one `.` step, which EmitIR writes as
    /// `this->template m_1<T>`.
    priv fn _write_args(self, lead: *FunctionDecl, call: *Expr) {
        var *ce  = cast<CallExpr>(call)
        var *id? = dyn_cast<NamedIdentExpr>(ce->callee)
        var *ch? = dyn_cast<ChainExpr>(ce->callee)
        if id == &null && (ch == &null || ch->steps.size() != 1) {
            kairo::std::ice_fail(
                "FnForward: a forwarded call whose callee is no name and no one-step member chain",
            )
        }

        var *rep? = NameLookup::representative(lead)

        var v: [ChainType::GenericArg]
        for var i: usize = 0; i < lead->generic_params.size(); ++i {
            var *gp = lead->generic_params[i]
            var a   = ChainType::GenericArg{}
            a.name       = &null
            a.name_range = SourceRange::invalid()
            a.ty = unwrap!(self.sc->types->generic_param(rep, gp->index, gp->is_pack))
            v.push(a)
        }

        var items: unsafe *ChainType::GenericArg = &null
        if v.size() > 0 {
            items = unsafe (unwrap!(v.c_ptr_mutable()) as unsafe *ChainType::GenericArg)
        }

        if id != &null {
            id->generic_args.from_buf(items, v.size(), self.ctx)
        } else {
            unwrap!(ch)->steps.get(0)->generic_args.from_buf(items, v.size(), self.ctx)
        }
    }

    /// A read of parameter `p`, typed as X types one.
    fn param_use(self, p: *ParamDecl, at: SourceRange) -> *Expr {
        var *use = NamedIdentExpr::create(self.ctx, at, p->name)
        use->resolved_decl = p
        var *t? = self.tu.param_value_type(p)
        if p->is_const && !p->is_self && t != &null {
            t = self.sc->types->qualified(t, QUAL_CONST)
        }

        use->type_          = t
        use->value_category = Expr::ValueCategory::LValue
        return use
    }
}
