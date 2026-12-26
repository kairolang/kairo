/// --- The Kairo Project ------------------------- Sema/Lower/Atomic.k --- ///
///
/// Every read, write and update of an `atomic T` place becomes one call of a
/// backend helper (is_atomic_helper) on the place's address.
///
///   \detail
///     n                 ->  load(&n)
///     n = v             ->  store(&n, v)
///     n += v            ->  fetch_add(&n, v)
///     n *= v            ->  a compare-exchange loop around `*`
///     ++n, n++          ->  fetch_add(&n, 1)
///     n.swap(v)         ->  exchange(&n, v)
///     p->x, p atomic    ->  load(&p)->x
///
///     The operand of `&`, `++` and `--`, the left side of an assignment, a
///     capture's name and the operand of `typeof` name the place itself; any
///     other expression of atomic type is a read. The helpers take and yield
///     plain values, so after this pass no expression but a place has an
///     atomic type.
///
///     The right side of an update is evaluated before the place is read: the
///     read and the write are one operation, and `v` may touch the place.
///
///     After NarrowedAccessLowering, the last pass that builds a place out of a
///     nullable. Before OperatorLowering, which lowers the enum operator a loop
///     applies, and before SequenceLowering, which orders the operands of a
///     helper call as any call's.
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
ffi "c++" import "llvm/ADT/DenseSet.h"

import AST::DeclFacts::peel_ref
import AST::ExprFacts::strip_parens
import AST::LangItems::{
    PreambleHelper,
    is_atomic_helper,
}
import AST::Node::Base::{
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::VariableDecl
import AST::Node::Expressions::{
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    CastMode,
    ClosureExpr,
    ParenExpr,
    REMAKE_DEAD,
    REMAKE_MAYBE,
    StmtExpr,
    SubscriptExpr,
    TypeOfExpr,
    UnaryOperatorExpr,
    UnsafeExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::{
    ExpressionStmt,
    WhileLoopStmt,
}
import AST::Node::Types::PointerType
import AST::OperatorFacts::OperatorFacts
import AST::Visitor::ASTWriter::{
    ASTWriter,
    ListBuilder,
}
import AST::ZeroSized::{
    ZstVerdict,
    zst_verdict,
}
import Location::SourceRange::SourceRange
import Sema::Check::ScopePlace::address_operand
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::AtomicMethod::{
    atomic_arg,
    atomic_exchanges,
    atomic_values,
}
import Token::TokenKind::TokenKind

/// What the parent of an expression does with it.
pub enum AtomicUse derives u8 {
    Value,  ///< reads it
    Place,  ///< names the place: nothing is read here
    Unread, ///< a statement of its own: its value goes nowhere
}

pub class AtomicLowering derives ASTWriter<AtomicLowering> {
    pub var  sc:    *SemaContext
    priv var synth: LowerSynth
    /// The use of the expression transformed next, taken by transform_expr.
    priv var _use: AtomicUse = AtomicUse::Value
    /// The update transform_expr dispatches: nothing reads its value.
    priv var _unread: bool = false
    /// The last statement of the statement expression being rewritten: its
    /// value is read, whatever statement it is.
    priv var _tail: *Stmt? = null
    /// The names of captures: a capture names its place.
    priv var _captures: llvm::DenseSet<u64>

    fn AtomicLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.synth = LowerSynth(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::Atomic)
        if self.sc->tu == &null || !self.sc->types->has_atomics() {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<AtomicLowering>::run(self, run_tu)
    }

    /// # reads

    fn transform_expr(self, en: *Expr?) -> *Expr? {
        if en == &null {
            return &null
        }

        var *e  = unwrap!(en)
        var use = self._use
        if self._captures.count(e as usize as u64) != 0 {
            use = AtomicUse::Place
        }

        // Parentheses and `unsafe` hand their use on to what they hold.
        var wraps = isa<ParenExpr>(e) || isa<UnsafeExpr>(e)
        self._use    = if (wraps) => (use) else => AtomicUse::Value
        self._unread = use == AtomicUse::Unread
        var *out = unwrap!(ASTWriter<AtomicLowering>::transform_expr(self, e))
        self._use = AtomicUse::Value
        if use != AtomicUse::Value || out->is_poisoned() || !LowerSynth::atomic_place(out) {
            return out
        }

        if self._names_place(out) {
            return self.synth.atomic_load(out)
        }

        // Typed after the place it initializes or the operand it wraps.
        out->type_          = canon_unqual(peel_ref(out->type_))
        out->value_category = Expr::ValueCategory::RValue
        return out
    }

    /// `e` spells a place, not a value that only carries a place's type.
    priv fn _names_place(self, e: *Expr) -> bool {
        if isa<UnaryOperatorExpr>(e) {
            return cast<UnaryOperatorExpr>(e)->op_token.kind == TokenKind::OpStar
        }

        return isa<NamedIdentExpr>(e) || isa<ChainExpr>(e) || isa<SubscriptExpr>(e)
    }

    /// The first step that yields an atomic value a later step reads splits
    /// the chain: the path up to it is a base of its own, so it is read once.
    fn transform_chain_expr(self, n: *ChainExpr) -> *Expr {
        var k: usize = n->steps.size()
        for var i: usize = 0; i + 1 < n->steps.size(); ++i {
            if LowerSynth::atomic_type(n->steps.get(i)->resolved_type) {
                k = i
                break
            }
        }

        if n->is_poisoned() || k == n->steps.size() {
            return ASTWriter<AtomicLowering>::transform_chain_expr(self, n)
        }

        return self.transform_chain_expr(self.synth.chain_split(n, k + 1))
    }

    fn transform_closure_expr(self, n: *ClosureExpr) -> *Expr {
        for var i: usize = 0; i < n->captures.size(); ++i {
            var *name? = n->captures.get(i)->name
            if name != &null && LowerSynth::atomic_place(name) {
                self._captures.insert(unwrap!(name) as usize as u64)
            }
        }

        return ASTWriter<AtomicLowering>::transform_closure_expr(self, n)
    }

    fn transform_type_of_expr(self, n: *TypeOfExpr) -> *Expr {
        self._use = AtomicUse::Place
        return ASTWriter<AtomicLowering>::transform_type_of_expr(self, n)
    }

    fn transform_expression_stmt(self, n: *ExpressionStmt) -> [*Stmt] {
        self._use = if (n == self._tail) => (AtomicUse::Value) else => AtomicUse::Unread
        return ASTWriter<AtomicLowering>::transform_expression_stmt(self, n)
    }

    fn transform_stmt_expr(self, n: *StmtExpr) -> *Expr {
        var *saved? = self._tail
        self._tail = LowerSynth::tail_stmt(n)
        var *out = ASTWriter<AtomicLowering>::transform_stmt_expr(self, n)
        self._tail = saved
        return out
    }

    /// # methods

    /// The call of a method becomes its helper's before its operands are
    /// transformed: the receiver names the place, which nothing reads here.
    fn transform_call_expr(self, call: *CallExpr) -> *Expr {
        var unread = self._unread
        var *n     = self._method_call(call)
        var *out   = ASTWriter<AtomicLowering>::transform_call_expr(self, n)
        if out != n || n->is_poisoned() {
            return out
        }

        if n->helper_call == PreambleHelper::AtomicFetchAdd
            || n->helper_call == PreambleHelper::AtomicFetchSub {
            *n->args.get(1) = self._count(n->args[1], n->type_)
        }

        // The helper gives the value stored, and `store` gives none.
        if unread || n->helper_call != PreambleHelper::AtomicStore {
            return n
        }

        var stmts = self.list_builder<*Stmt>()
        return self.synth.store_stmts(n, &stmts)
    }

    /// The helper's call that the call `n` of an atomic's method is, on the
    /// place's address; `n` itself for any other call. The memory orders are
    /// in `helper_arg` (CallTyping), so their arguments go.
    priv fn _method_call(self, n: *CallExpr) -> *CallExpr {
        var *ce? = dyn_cast_if_present<ChainExpr>(strip_parens(n->callee))
        if ce == &null || n->is_poisoned() || !is_atomic_helper(n->helper_call) {
            return n
        }

        var h     = n->helper_call
        var *recv = unwrap!(self.synth.chain_receiver(ce))
        var dot = ce->steps.get(ce->steps.size() - 1)->access_kind == ChainExpr::AccessKind::Dot
        var args: [*Expr]
        args.push(if (dot) => (self.synth.addr_of(recv)) else => recv)
        for var p: usize = 1; p <= atomic_values(h); ++p {
            args.push(unwrap!(atomic_arg(n, p)))
        }

        // A failed exchange writes `expected`, which its marker names.
        var swapped = false
        if atomic_exchanges(h) {
            var *e? = address_operand(args[1])
            args[1] = self.synth.addr_of(if (e != &null) => (unwrap!(e)) else => args[1])
            swapped = n->arg_map[2] < n->arg_map[1]
        }

        // `desired:` written ahead of `expected` runs first: the arguments
        // stay as written, and CallLowering places them.
        if swapped {
            args = [args[0], args[2], args[1]]
        }

        var *made = cast<CallExpr>(
            self.synth.preamble_call(
                n->range,
                h,
                args,
                n->helper_arg,
                n->type_,
                Expr::ValueCategory::RValue,
            ),
        )

        made->adopt_sema(n)
        if swapped {
            var places = self.list_builder<i32>()
            places.push(0)
            places.push(2)
            places.push(1)
            places.freeze_into(&made->arg_map)
        }

        return made
    }

    /// # writes and updates

    /// The base class transforms the left side first, so it takes the use.
    fn transform_assign_operator_expr(self, n: *AssignOperatorExpr) -> *Expr {
        var unread = self._unread
        self._use = AtomicUse::Place
        ASTWriter<AtomicLowering>::transform_assign_operator_expr(self, n)
        if n->is_poisoned() || !LowerSynth::atomic_place(n->lhs) {
            return n
        }

        // A write that builds the object is no atomic operation: no other
        // thread can name the place yet.
        if n->ci_init || n->ci_elem_init || (n->remake & (REMAKE_DEAD | REMAKE_MAYBE)) != 0 {
            return n
        }

        var *t? = canon_unqual(peel_ref(n->lhs->type_))
        if n->op_token.kind == TokenKind::OpEqual {
            return self.synth.atomic_store(n->range, n->lhs, n->rhs)
        }

        var bin = OperatorFacts::compound_base(n->op_token.kind)
        var h = if (n->resolved_op == &null) => (self._fetch_of(bin, t))
                else => PreambleHelper::None
        if h == PreambleHelper::None {
            return self._loop(n, n->lhs, n->rhs, t)
        }

        if unread {
            return self._helper(
                n,
                h,
                [self.synth.addr_of(n->lhs), self._count(n->rhs, t)],
                t,
            )
        }

        // The place before the right side, as in the order written; the new
        // value from the old one, never from a second read.
        var stmts = self.list_builder<*Stmt>()
        var *p    = self._bind_place(n->lhs, &stmts)
        var *r = self.synth.bind(
            n->range,
            "rhs",
            canon_unqual(peel_ref(n->rhs->type_)),
            n->rhs,
            &stmts,
        )

        var *old = self._helper(
            n,
            h,
            [self._read(p, n->range), self._count(self._read(r, n->range), t)],
            t,
        )

        var *now = self._apply(n->range, bin, old, self._read(r, n->range), t)
        stmts.push(ExpressionStmt::create(self.ctx, n->range, now))
        return self.synth.stmt_expr(n, &stmts, t)
    }

    fn transform_unary_operator_expr(self, n: *UnaryOperatorExpr) -> *Expr {
        var unread = self._unread
        var k      = n->op_token.kind
        var step   = k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus
        if step || (k == TokenKind::OpAmp && n->is_prefix()) {
            self._use = AtomicUse::Place
        }

        ASTWriter<AtomicLowering>::transform_unary_operator_expr(self, n)
        if !step || n->is_poisoned() || !LowerSynth::atomic_place(n->operand) {
            return n
        }

        var *t? = canon_unqual(peel_ref(n->operand->type_))
        var bin = if (k == TokenKind::OpPlusPlus) => (TokenKind::OpPlus) else => TokenKind::OpMinus
        var h = if (n->resolved_op == &null) => (self._fetch_of(bin, t))
                else => PreambleHelper::None
        if h == PreambleHelper::None {
            return self._loop(n, n->operand, &null, t)
        }

        var *old = self._helper(
            n,
            h,
            [self.synth.addr_of(n->operand), self._count(self._one(n->range, t), t)],
            t,
        )

        if unread || n->is_postfix() {
            return old
        }

        return self._apply(n->range, bin, old, self._one(n->range, t), t)
    }

    /// The fetch helper that does `place op= v` on a T in one operation, None
    /// where only a loop does.
    priv fn _fetch_of(self, bin: TokenKind, t: *Type?) -> PreambleHelper {
        var h = PreambleHelper::None
        if bin == TokenKind::OpPlus {
            h = PreambleHelper::AtomicFetchAdd
        } else if bin == TokenKind::OpMinus {
            h = PreambleHelper::AtomicFetchSub
        } else if bin == TokenKind::OpAmp {
            h = PreambleHelper::AtomicFetchAnd
        } else if bin == TokenKind::OpPipe {
            h = PreambleHelper::AtomicFetchOr
        } else if bin == TokenKind::OpCaret {
            h = PreambleHelper::AtomicFetchXor
        }

        // A float's update rounds and contracts as the operator on a plain one.
        var *b?  = dyn_cast_if_present<BuiltinType>(t)
        var adds = h == PreambleHelper::AtomicFetchAdd || h == PreambleHelper::AtomicFetchSub
        var fits = b != &null && b->info()->is_integer()
        if adds {
            fits = fits || isa_and_present<PointerType>(t)
        } else {
            fits = fits || b != &null && b->builtin == BuiltinKind::Bool
        }

        return if (fits) => (h) else => PreambleHelper::None
    }

    /// The operand `v` of a fetch on a T. A pointer moves by elements, and by
    /// none where the pointee is zero-sized, which only the instance may know.
    priv fn _count(self, v: *Expr, t: *Type?) -> *Expr {
        var *p? = dyn_cast_if_present<PointerType>(t)
        if p == &null || zst_verdict(p->pointee) == ZstVerdict::No {
            return v
        }

        return self.synth.preamble_call(
            v->range,
            PreambleHelper::Step,
            [v],
            p->pointee,
            v->type_,
            Expr::ValueCategory::RValue,
        )
    }

    priv fn _one(self, at: SourceRange, t: *Type?) -> *Expr {
        if isa<PointerType>(unwrap!(t)) {
            return self.synth.int_literal(at, 1, BuiltinKind::ISize)
        }

        return self.synth.typed_int_literal(at, 1, unwrap!(t))
    }

    /// `old op v`, the value an update leaves. C++ promotes an operator on
    /// two bools to int.
    priv fn _apply(self,
                   at:  SourceRange,
                   bin: TokenKind,
                   old: *Expr,
                   v:   *Expr,
                   t:   *Type?) -> *Expr {
        var *b = BinaryOperatorExpr::create(
            self.ctx,
            at,
            old,
            v,
            self.synth.punct(at, bin),
        )

        b->type_          = t
        b->value_category = Expr::ValueCategory::RValue
        if t != self.sc->builtin(BuiltinKind::Bool) {
            return b
        }

        return self.synth.cast_to(at, b, t, CastMode::Default)
    }

    /// The update `n` of `place` that no single fetch does:
    ///
    ///   ({ var p = &place; var r = rhs; var old = load(p)
    ///      var now = old; now op= r
    ///      while !cas_weak(p, &old, now) { now = old; now op= r }
    ///      now })
    ///
    /// A failed exchange leaves the value it found in `old`. The operator is
    /// `n`'s own on a plain T, so it wraps, crashes and resolves as there.
    priv fn _loop(self, n: *Expr, place: *Expr, rhs: *Expr?, t: *Type?) -> *Expr {
        var at                   = n->range
        var stmts                = self.list_builder<*Stmt>()
        var *p                   = self._bind_place(place, &stmts)
        var r:    *VariableDecl? = null
        if rhs != &null {
            r = self.synth.bind(
                at,
                "rhs",
                canon_unqual(peel_ref(rhs->type_)),
                rhs,
                &stmts,
            )
        }

        var *old = self.synth.bind(
            at,
            "old",
            t,
            self._helper(n, PreambleHelper::AtomicLoad, [self._read(p, at)], t),
            &stmts,
        )

        var *now = self.synth.bind(at, "now", t, self._read(old, at), &stmts)
        stmts.push(self._step(n, now, r, t))

        var *swapped = self.synth.preamble_call(
            at,
            PreambleHelper::AtomicCasWeak,
            [self._read(p, at), self.synth.addr_of(self._read(old, at)), self._read(now, at)],
            &null,
            self.sc->builtin(BuiltinKind::Bool),
            Expr::ValueCategory::RValue,
        )

        var *again = AssignOperatorExpr::create(
            self.ctx,
            at,
            self._read(now, at),
            self._read(old, at),
            self.synth.punct(at, TokenKind::OpEqual),
        )

        again->type_          = t
        again->value_category = Expr::ValueCategory::LValue
        var retry: [*Stmt]
        retry.push(ExpressionStmt::create(self.ctx, at, again))
        retry.push(self._step(n, now, r, t))
        stmts.push(
            WhileLoopStmt::create(
                self.ctx,
                at,
                self.synth.logical_not(at, swapped),
                self.synth.block(at, retry),
            ),
        )

        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(n)
        var was = u != &null && u->is_postfix()
        stmts.push(
            ExpressionStmt::create(
                self.ctx,
                at,
                self._read(if (was) => (old) else => now, at),
            ),
        )

        return self.synth.stmt_expr(n, &stmts, t)
    }

    /// The update `n` with the local `now` in the place's stead.
    priv fn _step(self, n: *Expr, now: *VariableDecl, r: *VariableDecl?, t: *Type?) -> *Stmt {
        var *to = self._read(now, n->range)
        if isa<UnaryOperatorExpr>(n) {
            var *from = cast<UnaryOperatorExpr>(n)
            var *u = UnaryOperatorExpr::create(
                self.ctx,
                n->range,
                to,
                from->op_token,
                from->fix,
            )

            u->adopt_sema(n)
            u->type_          = t
            u->value_category = Expr::ValueCategory::LValue
            u->resolved_op    = from->resolved_op
            u->op_via_free    = from->op_via_free
            u->op_instance    = from->op_instance
            return ExpressionStmt::create(self.ctx, n->range, u)
        }

        var *from = cast<AssignOperatorExpr>(n)
        var *a = AssignOperatorExpr::create(
            self.ctx,
            n->range,
            to,
            self._read(unwrap!(r), n->range),
            from->op_token,
        )

        a->adopt_sema(n)
        a->type_          = t
        a->value_category = Expr::ValueCategory::LValue
        a->resolved_op    = from->resolved_op
        a->op_via_free    = from->op_via_free
        a->op_instance    = from->op_instance
        a->no_wrap        = from->no_wrap
        a->lane_scalar    = from->lane_scalar
        return ExpressionStmt::create(self.ctx, n->range, a)
    }

    /// `var p = &place`.
    priv fn _bind_place(self, place: *Expr, stmts: *ListBuilder<*Stmt>) -> *VariableDecl {
        var *addr = self.synth.addr_of(place)
        return self.synth.bind(place->range, "place", addr->type_, addr, stmts)
    }

    priv fn _read(self, vd: *VariableDecl, at: SourceRange) -> *Expr {
        return self.synth.use_of(vd, at, Expr::ValueCategory::LValue)
    }

    /// The sequentially consistent helper call `h(args)` in place of `n`, a T.
    priv fn _helper(self, n: *Expr, h: PreambleHelper, const args: [*Expr], t: *Type?) -> *Expr {
        return self.synth.preamble_call(
            n->range,
            h,
            args,
            &null,
            t,
            Expr::ValueCategory::RValue,
        )
    }
}
