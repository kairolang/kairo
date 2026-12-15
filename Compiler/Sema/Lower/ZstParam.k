/// --- The Kairo Project ------------------------ Sema/Lower/ZstParam.k --- ///
///
/// A `void` parameter takes no argument slot: the function forwards
/// to a twin without it.
///
///   \detail
///       fn log(a: void, x: i32) -> void { sink(x) }
///     ->
///       @always_inline inline fn log(a: void, x: i32) -> void {
///           __kairo_erased_log_0(x); return
///       }
///       fn __kairo_erased_log_0(x: i32) -> void { var a: void = (); sink(x) }
///
///     The function keeps its identity and its full signature: every
///     lookup, overload set, call, `fn` value, witness, header and importer
///     names it, as typed, and nothing is retargeted. It is inlined at every
///     call, the inlining done by the backend at every optimization level,
///     so each call becomes a direct call of the twin with the `void`
///     arguments evaluated and no slot for them. Where it is not inlined
///     (its address taken as a `fn` value, a witness entry, a call left to a
///     generic instance) it is the thunk: the full signature, forwarding.
///     The twin is FnForward::mint's, under a reserved name (SC017E keeps a
///     user from spelling it), in no symbol table: only the backend sees it.
///
///   \par Which functions
///     A non-generic Kairo function defined here, by a block, with at least
///     one by-value `void` parameter that is not `self`, and none of: a
///     member of a generic record or extension, a block-scope function, a
///     redeclared one (a prototype or an out-of-line definition: one link,
///     so every head agrees on `inline`), an operator, a transfer
///     constructor, a generator, `async`, `eval`, `ffi` or
///     `@export` linkage, a handler, a calling convention, `@target`, a
///     `where` member, `main`, an ADT's generated member, one with a
///     by-value parameter that can be neither copied nor moved. Those keep the
///     unit argument (Speller::is_unit), which is always correct. Only
///     `void` is erased: an empty struct or another zero-sized record stays
///     an empty-class argument.
///
///   \par A constructor
///       fn C(self, a: void, x: i32) { B::B(self, a, x); self.x = x }
///     ->
///       @always_inline inline fn C(self, a: void, x: i32) { C::C(self, x) }
///       priv fn C(self, x: i32) { B::B(self, (), x); var a: void = (); self.x = x }
///
///     C++ builds bases and fields in a constructor and nowhere else, so the
///     twin is one too and the forwarder delegates to it. A constructor has
///     no name of its own: one whose twin takes as many arguments as another
///     constructor of the record, or would be its default or a transfer
///     constructor, keeps the unit argument (_ctor_twin_ok). CtorInitCheck's
///     cut moves to the twin with the body, its count grown by the locals
///     put in S_pre.
///
///   \par A virtual method
///     The method stays virtual with its full signature, since an override
///     anywhere, in C++ too, has to match it. The twin is not virtual: each
///     vtable entry is the thunk to its own class's twin, and a call bound
///     without the vtable (`B::m(b, (), 3)`, a devirtualized one) is a
///     direct call of the twin.
///
///   \par A zero-sized value for a `void` parameter
///     OverloadResolution and a `fn` value's call accept one
///     (TypeUtil::zst_to_void_arg); here it becomes `({ var t = arg; () })`,
///     the argument evaluated once, in its place, and the unit passed, or
///     `()` alone when the argument has no effect (LowerSynth::pure). The
///     explicit `m as void` (Cast.k, rung 1d) becomes the same; as a whole
///     statement it is the block `{ var t = m; }`, or `{ }`.
///
///   \par An unsafe constructor beside a safe one
///     A constructor RedeclMerge tagged (FunctionDecl::unsafe_ctor_tag)
///     leaves the tree for its backend form, which holds its body and takes
///     the unsafe tag last (FnForward::tag_twin), and every call bound to
///     it, in this TU or an importer, is bound to the form with the tag
///     passed (FnForward::tag_call). Here, before FieldInitLowering and
///     CtorInitLowering, so the form gets every constructor lowering, and
///     before PanicLowering and CallLowering, which read a call's callee.
///
///   Phase: LOWER, right after WhereDispatchLowering (every body is a
///   block, every `where` group folded) and before CopyMoveLowering, which
///   casts the forwarder's by-value MOVE arguments recorded here
///   (FnForward::forward). It inserts statements only into the twins it
///   mints; in a constructor's it keeps the count CtorInitLowering cuts at.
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

import AST::ASTSupport::FrozenList
import AST::AttrFacts::AttrFacts
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::DeclFacts::{
    decl_in_generic_scope,
    decl_is_ctor,
    decl_methods,
}
import AST::ExprFacts::{
    CalleeOpt,
    callee_decl,
}
import AST::LangItems::{
    LowerTargets,
    entry_point_name,
}
import AST::Mixin::Annotation::VisibilityKind
import AST::Mixin::FFILinkage::LinkageKind
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    canon_unqual,
}
import AST::Node::Casting::dyn_cast_if_present
import AST::Node::Declarations::{
    AbiKind,
    AdtRole,
    FnBodyKind,
    FnModifier,
    FunctionDecl,
    ParamDecl,
    StorageClass,
    TransferKind,
    VariableDecl,
}
import AST::Node::Expressions::{
    CallExpr,
    TypeCastExpr,
}
import AST::Node::Statements::{
    CompoundStmt,
    DeclStmt,
    ExpressionStmt,
}
import AST::Node::Types::FunctionPointerType
import AST::ParamMode::ParamMode
import AST::Visitor::ASTWriter::{
    ASTWriter,
    ListBuilder,
}
import Sema::Check::BaseInit::base_init_stmt
import Sema::Check::ClassLifecycle::cannot_move
import Sema::Check::CtorInit::CtorNameFind
import Sema::Lower::FnForward::{
    DeclRemap,
    FnForward,
}
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::FlagSet::FlagSet
import Support::NullAddr::is_null_addr

pub class ZstParamLowering derives ASTWriter<ZstParamLowering> {
    pub var  sc:    *SemaContext
    priv var tu:    TypeUtil
    priv var synth: LowerSynth
    priv var fwd:   FnForward

    fn ZstParamLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.tu    = TypeUtil(sc)
        self.synth = LowerSynth(sc)
        self.fwd   = FnForward(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::ZstParam)
        if self.sc->tu == &null {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<ZstParamLowering>::run(self, run_tu)
    }

    fn transform_function_decl(self, n: *FunctionDecl) -> [*Decl] {
        // Children first: the body's calls get their arguments below.
        var out = ASTWriter<ZstParamLowering>::transform_function_decl(self, n)
        if n->unsafe_ctor_tag {
            var me: *Decl = n
            var *c        = self.fwd.fill_tag_twin(n)
            for var i: usize = 0; i < out.size(); ++i {
                if out[i] == me {
                    out[i] = c
                }
            }

            return out
        }

        var keep:   [bool]
        var erased: [usize]
        if !self._splits(n, &keep, &erased) {
            return out
        }

        out.push(self._split(n, keep, erased))
        return out
    }

    fn transform_call_expr(self, n: *CallExpr) -> *Expr {
        var *out = ASTWriter<ZstParamLowering>::transform_call_expr(self, n)
        if n->is_poisoned() {
            return out
        }

        self.fwd.tag_call(n)

        var *f? = dyn_cast_if_present<FunctionDecl>(
            callee_decl(
                n,
                FlagSet<CalleeOpt, u8>(CalleeOpt::CtorDecl).plus(
                    CalleeOpt::FunctorOp,
                ),
            ),
        )

        if f != &null {
            var *fd = unwrap!(f)
            if n->arg_map.size() != fd->params.size() {
                return out
            }

            for var i: usize = 0; i < fd->params.size(); ++i {
                var *p = fd->params[i]
                var k  = n->arg_map[i]
                if k < 0 || p->is_self || p->is_pack || (k as usize) >= n->args.size() {
                    continue
                }

                self._drop_into_unit(n, k as usize, self.tu.param_value_type(p))
            }

            return out
        }

        var *ct? = if (n->callee->type_ != &null) => (canon_unqual(n->callee->type_)) else => &null
        var *fp? = dyn_cast_if_present<FunctionPointerType>(ct)
        if fp == &null || unwrap!(fp)->params.size() != n->args.size() {
            return out
        }

        for var i: usize = 0; i < n->args.size(); ++i {
            self._drop_into_unit(n, i, unwrap!(fp)->params[i])
        }

        return out
    }

    fn transform_type_cast_expr(self, n: *TypeCastExpr) -> *Expr {
        var *out = ASTWriter<ZstParamLowering>::transform_type_cast_expr(
            self,
            n,
        )

        if !self._zst_to_void(n) {
            return out
        }

        return self._unit_of(n->operand)
    }

    /// `m as void` as a whole statement keeps only `m`'s effects, in a block
    /// so a bound temporary still dies at the statement's end. A unit left
    /// as the statement would be an unused value to the backend.
    fn transform_expression_stmt(self, n: *ExpressionStmt) -> [*Stmt] {
        var *c? = dyn_cast_if_present<TypeCastExpr>(
            self.tu.strip_parens(n->expr),
        )

        if c == &null || !self._zst_to_void(unwrap!(c)) {
            return ASTWriter<ZstParamLowering>::transform_expression_stmt(
                self,
                n,
            )
        }

        var *a    = self.transform_child(unwrap!(c)->operand)
        var stmts = ListBuilder<*Stmt>(self.ctx)
        self._effects_of(a, &stmts)
        var *blk = CompoundStmt::create(self.ctx, n->range)
        stmts.freeze_into(&blk->body)
        return self._one_stmt(blk)
    }

    /// `n` is `m as void` on a zero-sized `m`. Cast.k accepts nothing else
    /// into `void`; the operand's own type may still be the `T?` of a
    /// narrowed read, so it is not re-judged.
    priv fn _zst_to_void(self, n: *TypeCastExpr) -> bool {
        return !n->is_poisoned()
            && !is_null_addr(n->operand)
            && self.tu.is_void(n->type_)
            && !self.tu.is_void(n->operand->type_)
    }

    /// The `k`-th argument of `n`, when a zero-sized value of another type
    /// passed for a `void` parameter of type `pt`, becomes the unit after
    /// its effects (_unit_of).
    priv fn _drop_into_unit(self, n: *CallExpr, k: usize, pt: *Type?) {
        var *a = n->args[k]
        if is_null_addr(a) || !self.tu.zst_to_void_arg(a->type_, pt) {
            return
        }

        (*n->args.get(k)) = self._unit_of(a)
    }

    /// `a`'s effects, once, in its place, on `stmts`: nothing for a read
    /// with none (LowerSynth::pure), else `var t = a`. Never `a` as a bare
    /// statement: clang flags a discarded name, an aggregate, a
    /// construction and a call of a `const` function as an unused value,
    /// and an unused local of a zero-sized type is quiet.
    priv fn _effects_of(self, a: *Expr, stmts: *ListBuilder<*Stmt>) {
        if !LowerSynth::pure(a) {
            self.synth.bind(a->range, "zst", a->type_, a, stmts)
        }
    }

    /// `()` after `a`'s effects (_effects_of): `({ var t = a; () })`, or
    /// `()` alone when `a` has none.
    priv fn _unit_of(self, a: *Expr) -> *Expr {
        if LowerSynth::pure(a) {
            return self.synth.unit(a->range)
        }

        var stmts = ListBuilder<*Stmt>(self.ctx)
        self._effects_of(a, &stmts)
        stmts.push(
            ExpressionStmt::create(
                self.ctx,
                a->range,
                self.synth.unit(a->range),
            ),
        )

        return self.synth.stmt_expr(
            a,
            &stmts,
            self.sc->builtin(BuiltinKind::Void),
        )
    }

    /// # which functions

    /// `n` is split. `keep` gets one entry per parameter (false for each
    /// erased one), `erased` the erased positions in order.
    priv fn _splits(self, n: *FunctionDecl, keep: *[bool], erased: *[usize]) -> bool {
        if n->is_implicit || n->is_poisoned() || n->body_recovered || !n->is_this_definition {
            return false
        }

        if n->body_kind != FnBodyKind::Block || n->body_block == &null || n->is_imported() {
            return false
        }

        if n->generic_params.size() > 0 || decl_in_generic_scope(n) {
            return false
        }

        if !Self::_plain_scope(n->semantic_dc) || !Self::_plain_scope(n->lexical_dc) {
            return false
        }

        // One link: a prototype or an in-class declaration would be a head
        // that does not say `inline`.
        if (n->first_decl() as usize) != (n as usize)
            || (n->next_in_chain() as usize) != (n as usize) {
            return false
        }

        if n->is_operator {
            return false
        }

        if n->is_generator || n->has_yield || n->is_async() || n->is_eval() || n->is_constexpr() {
            return false
        }

        if n->ffi_linkage != LinkageKind::None
            || n->call_conv != 0
            || n->transfer != TransferKind::NotTransfer {
            return false
        }

        if !AttrFacts::export_name(n).is_empty() || AttrFacts::target_entry(n) != &null {
            return false
        }

        if n->adt_role != AdtRole::None
            || n->ci_split != 0
            || n->class_alloc_op != 0
            || n->dynamic_layout != 0 {
            return false
        }

        if n->has_where() || n->where_lead != &null || n->where_group.size() > 0 {
            return false
        }

        if !n->is_method() && self.sc->ctx->get_spelling(n->name) == entry_point_name() {
            return false
        }

        var any = false
        for var i: usize = 0; i < n->params.size(); ++i {
            var *p   = n->params[i]
            var *pt? = self.tu.param_value_type(p)
            var e    = self._erases(p)
            // The forwarder hands each kept parameter on; one that can be
            // neither copied nor moved cannot be (SC182E for the same call
            // written by hand).
            if !e && !p->is_self && p->mode == ParamMode::Value && cannot_move(self.sc, pt) {
                return false
            }

            keep->push(!e)
            if e {
                erased->push(i)
                any = true
            }
        }

        return any && (!decl_is_ctor(n, self.ctx) || self._ctor_twin_ok(n, *keep, *erased))
    }

    /// A by-value `void` parameter: no slot in the twin.
    priv fn _erases(self, p: *ParamDecl) -> bool {
        return !p->is_self
            && !p->is_pack
            && p->mode == ParamMode::Value
            && self.tu.is_void(self.tu.param_value_type(p))
    }

    /// The backend tells constructor `n`'s twin from every other constructor
    /// of the record by its argument count alone, and `n`'s base
    /// initializers, which run before the twin's locals exist, only pass an
    /// erased parameter on.
    priv fn _ctor_twin_ok(self,
                          n:            *FunctionDecl,
                          const keep:   [bool],
                          const erased: [usize]) -> bool {
        var *owner?       = NameLookup::representative(unwrap!(n->semantic_dc)->dc_owner)
        var kept:   usize = 0
        var own           = false
        for var i: usize = 0; i < n->params.size(); ++i {
            var *p = n->params[i]
            if !keep[i] || p->is_self {
                continue
            }

            if p->is_pack {
                return false
            }

            kept += 1
            own = NameLookup::representative(
                self.tu.record_decl(self.tu.param_value_type(p)),
            ) == owner
        }

        // the default constructor, or a transfer one
        if kept == 0 || (kept == 1 && own) {
            return false
        }

        var ms = decl_methods(owner)
        for var i: usize = 0; i < ms.size(); ++i {
            var *m = ms[i]
            if is_null_addr(m) || m == n || !decl_is_ctor(m, self.ctx) {
                continue
            }

            // `m`'s own count, and its twin's
            var total: usize = 0
            var voids: usize = 0
            for var k: usize = 0; k < m->params.size(); ++k {
                var *p = m->params[k]
                if p->is_pack {
                    return false
                }

                total += (!p->is_self) as usize
                voids += self._erases(p) as usize
            }

            if m->generic_params.size() > 0 || total == kept || total - voids == kept {
                return false
            }
        }

        var body = unwrap!(n->body_block)->body
        var find = CtorNameFind()
        for var i: usize = 0; i < self._lead_inits(body); ++i {
            var *c = unwrap!(base_init_stmt(body[i]))
            for var k: usize = 0; k < c->args.size(); ++k {
                if !self._names_erased(n, erased, c->args[k]) {
                    find.dispatch_expr(c->args[k])
                }
            }
        }

        for var i: usize = 0; i < erased.size(); ++i {
            var p: *Decl = n->params[erased[i]]
            if p in find.decls {
                return false
            }
        }

        return true
    }

    /// How many of `body`'s first statements are base initializers.
    priv fn _lead_inits(self, const body: FrozenList<*Stmt>) -> usize {
        var k: usize = 0
        while k < body.size() && base_init_stmt(body[k]) != &null {
            k += 1
        }

        return k
    }

    /// `e` is the name of one of `n`'s erased parameters.
    priv fn _names_erased(self, n: *FunctionDecl, const erased: [usize], e: *Expr) -> bool {
        var *d? = self.tu.name_decl(self.tu.strip_parens(e))
        for var i: usize = 0; i < erased.size(); ++i {
            if d == n->params[erased[i]] {
                return true
            }
        }

        return false
    }

    /// A file, a module, or a record or extension body: where a function's
    /// twin can stand beside it.
    priv static fn _plain_scope(dc: *DeclContext?) -> bool {
        if dc == &null {
            return false
        }

        var k = unwrap!(dc)->dc_kind
        return k == DeclContextKind::TranslationUnit
            || k == DeclContextKind::Module
            || k == DeclContextKind::Class
            || k == DeclContextKind::Struct
            || k == DeclContextKind::Extension
    }

    /// # the split

    /// `n`'s twin, minted with `n`'s body and kept parameters; `n` becomes
    /// the inline forwarder. Returns the twin, for the caller to place
    /// right after `n`.
    priv fn _split(self,
                   n:            *FunctionDecl,
                   const keep:   [bool],
                   const erased: [usize]) -> *FunctionDecl {
        var name = self.tu.decl_name(n)
        var ctor = decl_is_ctor(n, self.ctx)
        // A constructor's twin is private: only the forwarder delegates to
        // it, and no C++ trait may see it.
        var *c = self.fwd.mint(
            n,
            if ctor => n->name
            else => self.synth.ident(
                n->range,
                LowerTargets::erased_twin(name, erased),
            ),
            if ctor => VisibilityKind::Private else => n->visibility,
            keep,
        )

        // The vtable entry is `n`, the thunk.
        if c->abi == AbiKind::Virtual || c->abi == AbiKind::Override {
            c->abi = AbiKind::None
        }

        var *body       = unwrap!(c->body_block)
        var old         = body->body
        var head        = ListBuilder<*Stmt>(self.ctx)
        var from: usize = 0
        if ctor {
            from = self._lead_inits(old)
            for var i: usize = 0; i < from; ++i {
                var *b = unwrap!(base_init_stmt(old[i]))
                for var k: usize = 0; k < b->args.size(); ++k {
                    if self._names_erased(n, erased, b->args[k]) {
                        (*b->args.get(k)) = self.synth.unit(b->args[k]->range)
                    }
                }

                head.push(old[i])
            }

            // S_pre and S_post get the locals each: one shared by both would
            // be a slot (ci_slots).
            if n->ci_split != 0 {
                var cut = n->ci_split as usize
                self._with_locals(n, erased, old, from, cut, &head)
                from = cut

                self.fwd.move_ctor_facts(c, n)
                c->ci_split += erased.size() as u32
            }
        }

        self._with_locals(n, erased, old, from, old.size(), &head)
        head.freeze_into(&body->body)

        self.fwd.fresh_params(n, keep)
        var *fb = CompoundStmt::create(self.ctx, n->range)
        var fs  = ListBuilder<*Stmt>(self.ctx)
        var fwd = self.fwd.forward(n, c, n->range, keep)
        for var i: usize = 0; i < fwd.size(); ++i {
            fs.push(fwd[i])
        }

        fs.freeze_into(&fb->body)
        n->body_kind          = FnBodyKind::Block
        n->body_block         = fb
        n->body_expr          = &null
        n->is_this_definition = true

        // Inlined at every call, in every TU: its body is interface text.
        n->modifiers     = n->modifiers | FnModifier::IsInline
        n->always_inline = true
        self.fwd.move_hints(c, n) // the hints are about the body, which the twin holds.

        n->erased_pair = c
        c->erased_pair = n
        return c
    }

    /// Statements [from, to) of `n`'s old body on `out`, after a local per
    /// erased parameter holding its one value, under its own name: the
    /// statements read it, take its address or capture it as before.
    priv fn _with_locals(self,
                         n:            *FunctionDecl,
                         const erased: [usize],
                         const body:   FrozenList<*Stmt>,
                         from:         usize,
                         to:           usize,
                         out:          *ListBuilder<*Stmt>) {
        var rm = DeclRemap(self.ctx)
        for var i: usize = 0; i < erased.size(); ++i {
            var *p = n->params[erased[i]]
            var *vd = VariableDecl::create(
                self.ctx,
                p->range,
                p->name,
                StorageClass::Var,
            )

            vd->type_       = p->type_
            vd->init        = self.synth.unit(p->range)
            vd->semantic_dc = p->semantic_dc
            vd->lexical_dc  = p->lexical_dc
            out->push(DeclStmt::create(self.ctx, p->range, vd))
            rm.from.push(p)
            rm.to.push(vd)
        }

        for var i = from; i < to; ++i {
            rm.remap(body[i])
            out->push(body[i])
        }
    }
}
