/// --- The Kairo Project -------------------- Sema/Lower/NullableType.k --- ///
///
/// `T?` is `::builtin::Null<T>` to C++, the `null` literal is that
/// record's null, and `a = e` of a temporary object `T` moves `e` once.
///
///   \detail
///     Three rewrites (Compiler/Spec/Nullables.md#the-canonical-type-and-its-record, §5 step 4):
///
///       i32?            canonical NullableType  ->  lowered = record(Null, [i32])
///       null : i32?     NullLiteralExpr         ->  VariantInitExpr Null<i32>::Null
///       &null : (*T)?   NullLiteralExpr         ->  the same: a nullable pointer's
///                                                   null is the nullable's (1.3)
///       a = e           `a: T?`, `e` a temporary `T`  ->  a.__kairo_assign_temp(e)
///
///     C++'s `=` would build a `Null<T>` from `e` and move that in, a second
///     move of the same value. The member ends what `a` holds and moves `e`
///     straight in. It takes only a value that is new for certain: one read
///     out of `a`'s own payload would be ended before it is moved. It returns
///     `a`, so the node is the value `=` was.
///
///     A TYPE is not rewritten in the tree: every canonical `T?` gets the
///     record it is (NullableType::lowered), and codegen spells and plans
///     through that slot. Canonicals are build-wide and interned, `T?` sits
///     inside instance keys (`Box<i32?>`), pointers (`*(i32?)`) and
///     function types, and an expression's type is often a canonical no
///     written type names (`var b = find(3)`); re-keying all of them is the
///     repointing that breaks deduction. So the pass walks the
///     canonical TABLE, not the tree: whatever `T?` any TU minted is lowered,
///     and one this TU never uses costs one record. `T?`'s inner is the
///     record's argument as it is: `(i32?)?` is Null<i32?>, which spells
///     Null<Null<int>> through the inner's own slot, and since this
///     is the only writer there is one instance per C++ type. A dependent
///     inner gives the primary over it (SemaContext::lang_record), which is
///     what a generic body's `::builtin::Null<T>` is.
///
///     No VALUE conversion is rewritten. Sema checks `T -> T?` and
///     `null -> T?` (Conversion::_seq) but records no conversion node, as
///     for every implicit conversion; the record's two non-explicit
///     constructors (`Null(const T&)` / `Null(T&&)`, and the null
///     ones) make each of them C++ copy-initialization at every site --
///     initializer, assignment, return, argument, default, field default,
///     element. The null literal is the exception: bare, it has no C++
///     type, so an if-expression arm `null` against `5` would be a ternary
///     over `null_t` and `int`; typed, it is a Null, and the other arm
///     converts to it.
///
///   Phase: LOWER, after CopyMoveLowering and immediately before
///   OperatorLowering. After: CopyMoveLowering decides a transfer from the
///   value's lifecycle, which ClassLifecycle answers for a NullableType
///   from its inner; a freshly minted Null<Uniq> instance would have
///   no facts yet, the `T&&` would be lost and clang would pick the
///   deleted copy. Before OperatorLowering, so the null tests and coalesces
///   that land later (CoalesceLowering, NullTestLowering,
///   NarrowedAccessLowering: they go just before this pass) still see
///   NullableType; this pass is the LAST nullable one.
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

import AST::ExprFacts
import AST::LangItems::{
    LowerTargets,
    WellKnownType,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinType,
    RecordType,
    canon_quals,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    AdtRole,
    EnumDecl,
    FunctionDecl,
    ParamDecl,
}
import AST::Node::Expressions::{
    AnonInitializerExpr,
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    IfExpr,
    NamedInitializerExpr,
    ParenExpr,
    REMAKE_DEAD,
    REMAKE_MAYBE,
    StmtExpr,
    SubscriptExpr,
    UnaryOperatorExpr,
    VariantInitExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
    NullLiteralExpr,
}
import AST::Node::Types::{
    NullableType,
    PointerType,
}
import AST::Visitor::ASTWriter::{
    ASTWriter,
    ListBuilder,
}
import Native::Thread::sema_mint_rank
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

pub class NullableTypeLowering derives ASTWriter<NullableTypeLowering> {
    pub var  sc:       *SemaContext
    priv var tu:       TypeUtil
    priv var _en:      *EnumDecl?     = null  ///< the Null lang item's pattern.
    priv var _null_ix: u32            = 0     ///< its payload-less variant's tag.
    priv var synth:    LowerSynth
    priv var _assign:  *FunctionDecl? = null  ///< the layout's AdtRole::ValueAssign member.
    priv var _split:   bool           = false ///< in a constructor CtorInitLowering cut in two.

    fn NullableTypeLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.tu    = TypeUtil(sc)
        self.synth = LowerSynth(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::NullableType)
        if !self._find_null() {
            return
        }

        self._lower_types()
        self._assign = self.sc->nullable_member(
            AdtRole::ValueAssign,
            "NullableTypeLowering",
        )

        if self._assign == &null {
            kairo::std::ice_fail(
                "NullableTypeLowering: the Null layout has no " + LowerTargets::nullable_assign_temp() + "(); EnumLayoutLowering::_nullable_surface mints it",
            )
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<NullableTypeLowering>::run(self, run_tu)
    }

    /// For a tool that reads layouts (kals' hover) of a TU whose errors kept
    /// the lowerings out: gives every canonical `T?` its record and rewrites
    /// no tree.
    pub fn lower_types_for_tool(self) {
        if self._find_null() {
            self._lower_types()
        }
    }

    /// Finds the Null lang item's enum and its payload-less variant. False
    /// when there is none to find: no TU, or a build with no builtin root,
    /// which has no `T?` to lower to (a `T?` that reaches codegen then ICEs
    /// naming this pass, which is the truth: nothing could lower it).
    priv fn _find_null(self) -> bool {
        if self.sc->tu == &null {
            return false
        }

        if !self.sc->well_known->has(WellKnownType::Null) {
            return false
        }

        self._en = self.sc->nullable_enum()
        if self._en == &null {
            kairo::std::ice_fail(
                "NullableTypeLowering: the Null lang item is not an enum",
            )
        }

        var found = false
        for var i: usize = 0; i < self._en->variants.size(); ++i {
            var *v = self._en->variants[i]
            if !is_null_addr(v) && v->payload.is_empty() {
                self._null_ix = (i as u32)
                found         = true
            }
        }

        if !found {
            kairo::std::ice_fail(
                "NullableTypeLowering: the Null lang item has no payload-less variant",
            )
        }

        return true
    }

    /// Every canonical `T?` gets its record (file header). Poisoned or
    /// absent inners are skipped: the pipeline stopped before codegen.
    priv fn _lower_types(self) {
        // Every `T?` an earlier TU interned is lowered already; the walk
        // below would find nothing to do.
        if !self.sc->types->has_unlowered_nullables() {
            return
        }

        var all = self.sc->types->nullables()
        // Only the `T?`s a one-thread run would have interned by now: a TU
        // later in import order may have interned one already, typing on
        // another thread (NullableType::seen_rank). Its own lowering
        // takes it.
        var rank = *sema_mint_rank()
        for var i: usize = 0; i < all.size(); ++i {
            var *n = all[i]
            if n->lowered != &null || is_null_addr(n->inner) {
                continue
            }

            if rank != u64::MAX && n->seen_rank > rank {
                continue
            }

            var args: [*Type]
            args.push(n->inner)
            var *r? = self.sc->lang_record(WellKnownType::Null, &args)

            self.sc->types->set_nullable_lowered(n, r)
        }
    }

    /// The record `t` is to C++ when it is a `T?`, else null.
    priv fn _record_of(self, t: *Type?) -> *Type? {
        var *c? = canon_unqual(t)
        if c == &null || !isa<NullableType>(c) {
            return &null
        }

        return cast<NullableType>(c)->lowered
    }

    /// `null` and `&null` typed as a nullable: the record's null variant.
    /// `&null` against a plain pointer stays the null pointer.
    fn transform_null_literal_expr(self, n: *NullLiteralExpr) -> *Expr {
        if n->is_poisoned() {
            return n
        }

        var *r? = self._record_of(n->type_)
        if r == &null {
            return n
        }

        var *vi = VariantInitExpr::create(
            self.ctx,
            n->range,
            unwrap!(self._en),
            self._null_ix,
        )

        vi->adopt_sema(n)
        vi->type_          = r
        vi->value_category = Expr::ValueCategory::RValue
        return vi
    }

    fn transform_function_decl(self, n: *FunctionDecl) -> [*Decl] {
        var saved = self._split
        self._split = n->ci_split != 0
        var out = ASTWriter<NullableTypeLowering>::transform_function_decl(
            self,
            n,
        )

        self._split = saved
        return out
    }

    /// `a = e` -> `a.__kairo_assign_temp(e)` (file header).
    fn transform_assign_operator_expr(self, n: *AssignOperatorExpr) -> *Expr {
        var *out = ASTWriter<NullableTypeLowering>::transform_assign_operator_expr(
            self,
            n,
        )

        if !self._assigns_temporary(n) {
            return out
        }

        var *lhs? = self.tu.strip_parens(n->lhs)
        var *recv = unwrap!(lhs)
        var args  = ListBuilder<*Expr>(self.ctx)
        args.push(n->rhs)

        // Postfix `.` binds tighter than a prefix `*` or `unsafe`.
        if !isa<NamedIdentExpr>(recv) && !isa<ChainExpr>(recv) && !isa<SubscriptExpr>(recv) {
            recv = ParenExpr::create(self.ctx, recv->range, recv)
            recv->adopt_sema(unwrap!(lhs))
            recv->type_          = unwrap!(lhs)->type_
            recv->value_category = Expr::ValueCategory::LValue
        }

        var *call = cast<CallExpr>(
            self.synth.member_call(
                n->range,
                recv,
                self._assign,
                &args,
                n->type_,
            ),
        )

        call->value_category = n->value_category
        call->expr_flags     = n->expr_flags

        // `p.f = e` calls on the chain `p.f`, as `p.f.m(e)` written out
        // does: the passes that walk a receiver to its root read one chain.
        var *ch? = dyn_cast<ChainExpr>(recv)
        if ch != &null {
            var *step = cast<ChainExpr>(call->callee)
            var steps = ListBuilder<ChainExpr::Step>(self.ctx)
            for var i: usize = 0; i < ch->steps.size(); ++i {
                steps.push(*ch->steps.get(i))
            }

            steps.push(*step->steps.get(0))
            step->base         = ch->base
            step->variant_decl = ch->variant_decl
            steps.freeze_into(&step->steps)
        }

        return call
    }

    /// The assignment stores a new `T` into an ordinary, live `T?` place.
    priv fn _assigns_temporary(self, n: *AssignOperatorExpr) -> bool {
        // A store that builds its place (a constructor's first write, a
        // local after `finally()`), and one that is a user `op []=`, are
        // not this assignment.
        if n->is_poisoned()
            || n->op_token.kind != TokenKind::OpEqual
            || n->resolved_op != &null
            || (n->remake & (REMAKE_DEAD | REMAKE_MAYBE)) != 0
            || n->ci_init
            || n->ci_elem_init
            || ExprFacts::setter_store_target(n) != &null {
            return false
        }

        var *lt? = n->lhs->type_
        if lt == &null || lt->canonical == &null || canon_quals(lt->canonical) != 0 {
            return false
        }

        var *nt? = dyn_cast_if_present<NullableType>(canon_unqual(lt))
        var *rt? = n->rhs->type_
        if nt == &null || rt == &null || canon_unqual(rt) != nt->inner {
            return false
        }

        // A number, a pointer or a tag copies as it moves, so `=` is right.
        var *held = nt->inner
        if isa<BuiltinType>(held)
            || isa<PointerType>(held)
            || isa<RecordType>(held) && !self.synth.is_class_value(held) {
            return false
        }

        // Ahead of a split constructor's frontier `self.f` is a slot that
        // may hold no object, which EmitIR writes through the assignment.
        if self._split && self._is_own_field(n->lhs) {
            return false
        }

        return self._temporary(n->rhs)
    }

    priv fn _is_own_field(self, e: *Expr) -> bool {
        var *c? = dyn_cast_if_present<ChainExpr>(self.tu.strip_parens(e))
        if c == &null || c->steps.size() != 1 {
            return false
        }

        var *ni? = dyn_cast_if_present<NamedIdentExpr>(c->base)
        var *p? = if (ni != &null) => (dyn_cast_if_present<ParamDecl>(
                      ni->resolved_decl,
                  ))
                  else => &null
        return p != &null && p->is_self
    }

    /// `e` makes a new object for certain, so no part of the place assigned
    /// can be what it is. A name, a field, an element, a cast and a `match`
    /// may name existing storage and are not.
    priv fn _temporary(self, e: *Expr?) -> bool {
        var *x? = self.tu.strip_parens(e)
        if x == &null || x->value_category != Expr::ValueCategory::RValue {
            return false
        }

        if isa<CallExpr>(x)
            || isa<StmtExpr>(x)
            || isa<NamedInitializerExpr>(x)
            || isa<AnonInitializerExpr>(x)
            || isa<VariantInitExpr>(x) {
            return true
        }

        var *bo? = dyn_cast<BinaryOperatorExpr>(x)
        if bo != &null {
            return bo->resolved_op != &null
        }

        var *uo? = dyn_cast<UnaryOperatorExpr>(x)
        if uo != &null {
            return uo->resolved_op != &null
        }

        // C++'s `?:` is a new object when its arms are.
        var *ie? = dyn_cast<IfExpr>(x)
        if ie == &null || !self._temporary(ie->then_expr) || !self._temporary(ie->else_expr) {
            return false
        }

        for var i: usize = 0; i < ie->else_ifs.size(); ++i {
            if !self._temporary(ie->else_ifs.get(i)->body) {
                return false
            }
        }

        return true
    }
}
