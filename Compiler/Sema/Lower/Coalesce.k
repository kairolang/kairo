/// --- The Kairo Project ------------------------ Sema/Lower/Coalesce.k --- ///
///
/// The nullable operators that choose a value, and a `match` on a
/// `T?`, become the if-expressions Compiler/Spec/Nullables.md#operator-typing / 3.6 write.
///
///   \detail
///     Compiler/Spec/Nullables.md#coalesce-2.6, §5 step 1:
///
///       x ?? y        ->  if x? => x else y
///       x?.m          ->  if x? => x.m else null       (`?->` alike; a chain
///       x?.f(args)    ->  if x? => x.f(args) else null  tests left to right)
///       x as U?       ->  if x? => x as U? else null   (x: T?, the cast
///                                                       lifted by CastTyping)
///       unwrap!(x)    ->  if x? => x else <abort>      (a statement, see
///                                                       transform_unwrap_expr)
///       a === b       ->  (a? && b?) && a == b         (`*a == *b` through
///                                                       nullable pointers)
///       match x { case null { A } arms }
///                     ->  if !x? { A } else { match <x> { arms } }   (3.6)
///
///     The expansion is built TYPED, in the exact shape the typer gives the
///     same code written by hand, so the passes after this one lower it
///     with no knowledge of where it came from:
///
///       - the test is a postfix `x?` (bool, no resolved_op) whose operand
///         is the nullable: `null_test_of` classifies it, NullTestLowering
///         makes it `!x.is_null()`;
///       - the read of `x` in the then-arm is MARKED narrowed (narrowed_from
///         holds the `T?`, the node is typed `T`), as NullnessFlow::
///         read_value marks a proven read: NarrowedAccessLowering makes it
///         `x.__value()`;
///       - the if-expression is typed as the operator was, which EmitIR
///         spells as `(c ? a : b)`, each arm converted to that type.
///
///     The operand appears twice in the expansion, so it must be evaluated
///     once (SequenceLowering's rule). A place (`x`, `o.cache`, `p->c`:
///     LowerSynth::rereadable_place) is read twice. Anything else (a call, a
///     moved value, a nested expansion) is bound first to a `__kairo_coalK`
///     local in a statement expression, and the then-arm MOVES the value out
///     of it: CopyMoveLowering ran before this pass and never saw the
///     local, and a copy there would duplicate a move-only payload or run
///     its destructor one time too many.
///
///   Phase: LOWER, immediately before NullTestLowering (Sema.k). Before it
///   and NarrowedAccessLowering, which lower the test and the marked read
///   it builds; before NullableTypeLowering, so every type it reads is still
///   a NullableType. After CopyMoveLowering, whose `x as T?&&` on a last use
///   it finds as a non-place operand and binds.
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

import AST::LangItems::WellKnownType
import AST::Node::Base::{
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    QUAL_CONST,
    canon_has_const,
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
    AdtRole,
    VariableDecl,
}
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    CallExpr,
    IfExpr,
    MatchExpr,
    ParenExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
    UnwrapExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
    NullLiteralExpr,
}
import AST::Node::Statements::{
    CompoundStmt,
    ConditionalStmt,
    ExpressionStmt,
    MatchCase,
    MatchStmt,
}
import AST::Visitor::ASTWriter::{
    ASTWriter,
    ListBuilder,
}
import Location::SourceRange::SourceRange
import Sema::Lower::ImplicitConv::ImplicitConvLowering
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// The operand of an expansion, ready to be read twice: `test` is what the
/// null test asks, `value` the marked read for the then-arm. `decl` is the
/// local a non-place operand was bound to (null for a place), whose DeclStmt
/// the caller places in front of the expansion.
pub struct CoalesceOperand {
    var #test: *Expr?         = null
    var value: *Expr?         = null
    var decl:  *VariableDecl? = null
}

pub class CoalesceLowering derives ASTWriter<CoalesceLowering> {
    pub var  sc:    *SemaContext
    priv var synth: LowerSynth
    priv var tu:    TypeUtil

    fn CoalesceLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.synth = LowerSynth(sc)
        self.tu    = TypeUtil(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::Coalesce)
        if self.sc->tu == &null {
            return
        }

        // No builtin root: no `T?` was typed, so there is nothing to expand.
        if self.sc->well_known->get(WellKnownType::Null) == &null {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<CoalesceLowering>::run(self, run_tu)
    }

    /// # `??`

    /// `x ?? y`, its operands lowered first (`a ?? b ?? c` is `a ?? (b ?? c)`,
    /// and `x?.m ?? y` holds an expansion of its own on the left).
    fn transform_binary_operator_expr(self, n: *BinaryOperatorExpr) -> *Expr {
        // A `??` that borrows through a `?.` field path
        // (MoveCheck::_coalesce_borrows) is one select: the chain's tests,
        // then its field where it is, else the right operand. Expanding the
        // chain first would make its field a `T?` value, a copy.
        if n->op_token.kind == TokenKind::OpQuestionQuestion
            && self.sc->coalesce_borrows.count(n as usize as u64) != 0 {
            var *sp? = self.tu.strip_parens(n->lhs)
            if sp != &null && LowerSynth::safe_field_path(sp) {
                n->rhs = self.transform_child(n->rhs)
                return self._safe(cast<ChainExpr>(sp), &null, n)
            }
        }

        var *out = ASTWriter<CoalesceLowering>::transform_binary_operator_expr(
            self,
            n,
        )

        if n->op_token.kind == TokenKind::OpEqualEqualEqual {
            return self._identity(n, out)
        }

        if n->op_token.kind != TokenKind::OpQuestionQuestion {
            return out
        }

        if n->is_poisoned() || n->resolved_op != &null {
            return out
        }

        var *lt? = n->lhs->type_
        if lt == &null && n->type_ == &null {
            return self._untyped(n)
        }

        // A `??` OperatorTyping defers in a generic body (`x ?? 0` with x
        // an `I::Item?`) has no type until an instance: it is expanded all
        // the same, and the C++ conditional joins the arms per instance.
        // `??` has no C++ spelling, so nothing else can emit it.
        if n->type_ == &null {
            var *li? = if (lt != &null) => (self.tu.nullable_inner(
                           self.tu.as_value(lt),
                       ))
                       else => &null
            if li == &null || !li->is_dependent() {
                return out
            }
        }

        // A C++ reference to a `T?` (`v[0] ?? 1` of a `vector<i32?>`) is
        // read as the nullable it refers to, as _operand reads it.
        if lt == &null || self.tu.nullable_inner(self.tu.as_value(lt)) == &null {
            // SC065W: a left side that is never null is the value, and the
            // right side is never evaluated. Typing gave the `??` a type, so
            // that holds for every instance of a dependent one too.
            if lt != &null {
                return n->lhs
            }

            return out
        }

        var stmts = self.list_builder<*Stmt>()
        var opd   = self._operand(n->lhs, &stmts, "coal")
        // Read only in place (MoveCheck::_coalesce_borrows): the left
        // operand is a place read again, so both arms are lvalues and the
        // `?:` is the operand it picks, neither copied nor moved.
        var borrows = opd.decl == &null && self.sc->coalesce_borrows.count(n as usize as u64) != 0
        var *other = if (borrows) => (self._borrowed(n->rhs, unwrap!(opd.value)->type_))
                      else => n->rhs
        var *ie = self._select(
            n->range,
            unwrap!(opd.#test),
            opd.value,
            other,
            n->type_,
        )

        if borrows {
            ie->value_category = Expr::ValueCategory::LValue
        }

        return self._wrap(n, opd, &stmts, ie)
    }

    /// `x ?? y` whose `x` has no Kairo type (a duck call's result): no `T?`
    /// to classify a `x?` test on or to mark a proven read with, so both go
    /// through the layout's own members on the operand, which the instance
    /// resolves: `if x.is_null() => y else x.__value()`. A name is read
    /// again, anything else is bound once to an untyped local.
    priv fn _untyped(self, n: *BinaryOperatorExpr) -> *Expr {
        var *ref? = self.sc->nullable_member(
            AdtRole::ValueRef,
            "CoalesceLowering",
        )

        var *nul? = self.sc->nullable_member(
            AdtRole::IsNull,
            "CoalesceLowering",
        )

        var stmts = self.list_builder<*Stmt>()
        var opd   = CoalesceOperand{}
        var *x?   = self.tu.strip_parens(n->lhs)
        var *a    = n->lhs
        var *b    = n->lhs
        if isa_and_present<NamedIdentExpr>(x) {
            a = self._copy_name(cast<NamedIdentExpr>(unwrap!(x)))
            b = self._copy_name(cast<NamedIdentExpr>(unwrap!(x)))
        } else {
            var *vd = self.synth.bind(
                n->lhs->range,
                "coal",
                &null,
                n->lhs,
                &stmts,
            )

            opd.decl = vd
            a = self.synth.use_of(
                vd,
                n->lhs->range,
                Expr::ValueCategory::LValue,
            )

            b = self.synth.use_of(
                vd,
                n->lhs->range,
                Expr::ValueCategory::LValue,
            )
        }

        var no_args = self.list_builder<*Expr>()
        var *none = self.synth.member_call(
            n->range,
            a,
            nul,
            &no_args,
            self.sc->builtin(BuiltinKind::Bool),
        )

        var args = self.list_builder<*Expr>()
        var *val = self.synth.member_call(n->range, b, ref, &args, &null)
        val->value_category = Expr::ValueCategory::LValue
        var *ie = IfExpr::create(self.ctx, n->range, none, n->rhs, val)
        ie->value_category = Expr::ValueCategory::RValue
        return self._wrap(n, opd, &stmts, ie)
    }

    /// `y as const T&`, the right operand of a `??` that borrows: an
    /// lvalue whatever `y` is, so the `?:` joins it with the left payload
    /// without a copy. A temporary `y` lives to the end of the
    /// full-expression, or as long as the reference a hoisted operand binds
    /// to the whole (C++ extends it through `?:` and the cast).
    priv fn _borrowed(self, y: *Expr, t: *Type?) -> *Expr {
        var *ct? = self.sc->types->qualified(canon_unqual(t), QUAL_CONST)
        var *c = TypeCastExpr::create(
            self.ctx,
            y->range,
            y,
            self.sc->types->cxx_lref(ct),
        )

        c->type_          = ct
        c->value_category = Expr::ValueCategory::LValue
        return c
    }

    /// `(x ?? y)` takes the category its `??` lowers to. Typing gave the
    /// parens the `??`'s RValue; a `??` that borrows is an lvalue select,
    /// and parens left RValue make SequenceLowering bind a receiver
    /// `(x ?? y).m()` by value, a copy of the move-only payload.
    fn transform_paren_expr(self, n: *ParenExpr) -> *Expr {
        var *out = ASTWriter<CoalesceLowering>::transform_paren_expr(self, n)
        if !is_null_addr(n->inner) && n->inner->is_lvalue() {
            n->value_category = Expr::ValueCategory::LValue
        }

        return out
    }

    /// # `===`

    /// `a === b` -> `(a? && b?) && a == b` (Compiler/Spec/Nullables.md#identity), its operands
    /// already lowered. Only a nullable side is tested (`a === 5` is
    /// `a? && a == 5`); each `a` after its test is the marked read, so the
    /// `==` compares the VALUES, with the operator typing recorded on the
    /// `===` (OperatorTyping::_identity_eq) moved onto it for
    /// OperatorLowering. A nullable pointer compares pointees: both values
    /// are dereferenced, `*p == *q`. An operand that is no place is bound
    /// first, as for `??`, so each is evaluated once, left to right.
    priv fn _identity(self, n: *BinaryOperatorExpr, out: *Expr) -> *Expr {
        if n->is_poisoned() || n->type_ == &null {
            return out
        }

        var *lt? = n->lhs->type_
        var *rt? = n->rhs->type_
        if lt == &null || rt == &null {
            return out
        }

        var deref          = self.tu.identity_derefs(lt, rt)
        var stmts          = self.list_builder<*Stmt>()
        var tests: [*Expr]
        var bound          = false
        var *lv = self._identity_side(n->lhs, deref, &stmts, &tests, &bound)

        var *rv = self._identity_side(n->rhs, deref, &stmts, &tests, &bound)

        var *eq = BinaryOperatorExpr::create(
            self.ctx,
            n->range,
            lv,
            rv,
            self.synth.punct(n->range, TokenKind::OpEqualEqual),
        )

        eq->adopt_operator(n)
        eq->type_          = n->type_
        eq->value_category = Expr::ValueCategory::RValue

        var cond: *Expr? = null
        for var i: usize = 0; i < tests.size(); ++i {
            cond = self._and(n->range, cond, tests[i])
        }

        cond = self._and(n->range, cond, eq)
        if !bound {
            cond->expr_flags = n->expr_flags
            return cond
        }

        stmts.push(ExpressionStmt::create(self.ctx, n->range, cond))
        return self.synth.stmt_expr(n, &stmts, n->type_)
    }

    /// One operand of `===`: its test (when nullable) pushed on `tests`, and
    /// the value the `==` reads returned, dereferenced when `deref`.
    priv fn _identity_side(self,
                           e:            *Expr,
                           deref:        bool,
                           stmts:        *ListBuilder<*Stmt>,
                           @inout tests: [*Expr],
                           bound:        *bool) -> *Expr {
        var *v = e
        if self.tu.nullable_inner(self.tu.as_value(e->type_)) != &null {
            var opd = self._operand(e, stmts, "coal")
            if opd.decl != &null {
                *bound = true
            }

            tests.push(self._test(e->range, opd.#test))
            v = unwrap!(opd.value)
        }

        if !deref {
            return v
        }

        var *pt? = self.tu.pointee(self.tu.as_value(v->type_))
        if pt == &null {
            kairo::std::ice_fail(
                "CoalesceLowering: `===` through pointers on a side that is no pointer; OperatorTyping::_type_identity gate failure",
            )
        }

        var *d = UnaryOperatorExpr::create(
            self.ctx,
            e->range,
            v,
            self.synth.punct(e->range, TokenKind::OpStar),
            UnaryOperatorExpr::Fix::Prefix,
        )

        d->type_          = pt
        d->value_category = Expr::ValueCategory::LValue
        return d
    }

    /// `l && r`, typed bool; just `r` when `l` is null.
    priv fn _and(self, at: SourceRange, l: *Expr?, r: *Expr) -> *Expr {
        if l == &null {
            return r
        }

        var *both = BinaryOperatorExpr::create(
            self.ctx,
            at,
            l,
            r,
            self.synth.punct(at, TokenKind::OpAmpAmp),
        )

        both->type_          = self.sc->builtin(BuiltinKind::Bool)
        both->value_category = Expr::ValueCategory::RValue
        return both
    }

    /// # `match` on a `T?`

    /// `match x { case null { A } arms }` -> `if !x? { A } else { match <x> {
    /// arms } }` (Compiler/Spec/Nullables.md#match), where `<x>` is the marked read, so the
    /// match runs on the value. PatternCompilation built the match's tree
    /// over the arms after `case null` with the column `T` (null_arm); the
    /// arm stays in the list, unreached and emptied, so its index and every
    /// other arm's are what the tree names. A scrutinee that is no place is
    /// bound once and its value moved into the match. A scrutinee proven
    /// non-null is already the marked read of the value: arm 0 is emptied
    /// and no test is made.
    fn transform_match_stmt(self, n: *MatchStmt) -> [*Stmt] {
        var out = ASTWriter<CoalesceLowering>::transform_match_stmt(self, n)
        if !n->null_arm
            || is_null_addr(n->scrutinee)
            || n->scrutinee->is_poisoned()
            || n->cases.size() == 0 {
            return out
        }

        if self._proven_scrutinee(n->scrutinee) {
            self._take_null_arm(n->cases.get(0), n->range)

            return out
        }

        var stmts = self.list_builder<*Stmt>()
        var opd   = self._operand(n->scrutinee, &stmts, "coal")
        var *arm0 = n->cases.get(0)
        var *none = self._take_null_arm(arm0, n->range)
        n->scrutinee = unwrap!(opd.value)

        var *some = CompoundStmt::create(self.ctx, n->range)
        var sb    = self.list_builder<*Stmt>()
        sb.push(n)
        sb.freeze_into(&some->body)
        stmts.push(
            ((ConditionalStmt::create(
                self.ctx,
                n->range,
                self._absent(n->range, unwrap!(opd.#test)),
                none,
                some,
            ))),
        )

        var *blk = CompoundStmt::create(self.ctx, n->range)
        stmts.freeze_into(&blk->body)
        return self._one_stmt(blk)
    }

    /// The value form: `if x? => match <x> { arms } else A` (a value arm is
    /// always `=> expr`, S073E). An if-expression, as `??` is.
    fn transform_match_expr(self, n: *MatchExpr) -> *Expr {
        var *out = ASTWriter<CoalesceLowering>::transform_match_expr(self, n)

        if !n->null_arm
            || n->scrutinee == &null
            || unwrap!(n->scrutinee)->is_poisoned()
            || n->cases.size() == 0
            || n->type_ == &null {
            return out
        }

        var *arm0 = n->cases.get(0)
        if self._proven_scrutinee(unwrap!(n->scrutinee)) {
            self._take_null_arm(arm0, n->range)
            return out
        }

        if arm0->expression == &null {
            return out
        }

        var stmts = self.list_builder<*Stmt>()
        var opd   = self._operand(unwrap!(n->scrutinee), &stmts, "coal")
        var *a0?  = arm0->expression
        arm0->expression = &null
        n->scrutinee     = opd.value
        var *ie = self._select(n->range, unwrap!(opd.#test), (n), a0, n->type_)
        return self._wrap(n, opd, &stmts, ie)
    }

    /// The scrutinee of a match with a null arm is typed `T`: a place
    /// proven non-null (ControlTyping::match_proven_column), whose null arm
    /// no path reaches.
    priv fn _proven_scrutinee(self, s: *Expr) -> bool {
        return s->type_ != &null && self.tu.nullable_inner(self.tu.as_value(s->type_)) == &null
    }

    /// Arm 0's code as a block of its own, the arm left empty: one node is
    /// never reachable from two places, or every later pass would rewrite
    /// it twice.
    priv fn _take_null_arm(self, arm0: *MatchCase, at: SourceRange) -> *CompoundStmt {
        var *blk? = arm0->body
        if blk == &null {
            blk = CompoundStmt::create(self.ctx, arm0->range)
            if arm0->expression != &null {
                var b = self.list_builder<*Stmt>()
                b.push(
                    ExpressionStmt::create(
                        self.ctx,
                        arm0->range,
                        arm0->expression,
                    ),
                )

                b.freeze_into(&blk->body)
            }
        }

        arm0->body       = CompoundStmt::create(self.ctx, arm0->range)
        arm0->expression = &null
        return blk
    }

    /// `!test?`, typed bool.
    priv fn _absent(self, at: SourceRange, #test: *Expr) -> *Expr {
        var *no = UnaryOperatorExpr::create(
            self.ctx,
            at,
            self._test(at, #test),
            self.synth.punct(at, TokenKind::OpExclaim),
            UnaryOperatorExpr::Fix::Prefix,
        )

        no->type_          = self.sc->builtin(BuiltinKind::Bool)
        no->value_category = Expr::ValueCategory::RValue
        return no
    }

    /// # `?.` / `?->`

    /// `x?.m`, a field path through one or more `?.` / `?->` steps. Its base
    /// is lowered first; the steps name fields, never calls.
    fn transform_chain_expr(self, n: *ChainExpr) -> *Expr {
        var *out = ASTWriter<CoalesceLowering>::transform_chain_expr(self, n)

        if !n->has_optional_chaining() || n->is_poisoned() || n->type_ == &null {
            return out
        }

        return self._safe(n, &null, &null)
    }

    /// `x?.f(args)`: the call, arguments included, is the then-arm, so the
    /// callee chain is NOT expanded on its own; its base and the arguments
    /// are lowered first.
    fn transform_call_expr(self, n: *CallExpr) -> *Expr {
        var *callee? = self.tu.strip_parens(n->callee)
        var *ce?     = dyn_cast_if_present<ChainExpr>(callee)
        if ce == &null
            || !ce->has_optional_chaining()
            || n->is_poisoned()
            || ce->is_poisoned()
            || n->safe_result == &null {
            return ASTWriter<CoalesceLowering>::transform_call_expr(self, n)
        }

        if ce->base != &null {
            ce->base = self.dyn()->transform_expr(ce->base)
        }

        self.dyn()->rebuild_expr_list(&n->args)
        return self._safe(ce, n, &null)
    }

    /// Compiler/Spec/Nullables.md#safe-access for the chain `c` (the callee of `call`, when not
    /// null): every `?.` / `?->` step tests the value before it, left to
    /// right, and the then-arm is the chain with each of those reads marked
    /// narrowed and its separator made `.` / `->`:
    ///
    ///   a?.b?.c     ->  if a? && a.b? => a.b.c else null
    ///   p?->f(x)    ->  if p? => p->f(x) else null
    ///
    /// `&&` keeps each test on the path where the one before it held, so
    /// `a.b` is read only when `a` has a value, and the call and its
    /// arguments run only when every test held. The prefixes are places
    /// read again (a field path off a name is pure); a base that is no name
    /// is bound once. A `void` call becomes `if c { call }`.
    ///
    /// `bo`, when not null, is a `c ?? y` that borrows (`c` a
    /// LowerSynth::safe_field_path): the else arm is `y` as `const T&`
    /// instead of null, and the select is the lvalue it picks.
    priv fn _safe(self, c: *ChainExpr, call: *CallExpr?, bo: *BinaryOperatorExpr?) -> *Expr {
        var orig: *Expr = c
        if call? {
            orig = unwrap!(call)
        }

        if bo? {
            orig = unwrap!(bo)
        }

        // An atomic step that a `?` reads is read once: the steps after it are
        // a chain of their own, whose base is bound like any other.
        var end = self._atomic_cut(c)
        if end < c->steps.size() && !self._tests_before(c, end) {
            return self._safe(self.synth.chain_split(c, end), call, bo)
        }

        var stmts = self.list_builder<*Stmt>()

        // The base, readable once per test and once in the then-arm.
        var bvd: *VariableDecl? = null
        var *bx?                = self.tu.strip_parens(c->base)
        if bx != &null && (!isa<NamedIdentExpr>(bx) || LowerSynth::atomic_place(bx)) {
            bvd = self.synth.bind(
                unwrap!(c->base)->range,
                "safe",
                self.tu.as_value(unwrap!(c->base)->type_),
                c->base,
                &stmts,
            )
        }

        var base_marked = false

        var acc:   [ChainExpr::Step]
        var tests: [*Expr]
        for var i: usize = 0; i < end; ++i {
            var st = *c->steps.get(i)
            var qd = st.access_kind == ChainExpr::AccessKind::QuestionDot
            var qa = st.access_kind == ChainExpr::AccessKind::QuestionArrow
            if qd || qa {
                if i == 0 {
                    tests.push(
                        self._test(st.range, self._base_read(c, bvd, false)),
                    )

                    base_marked = true
                } else {
                    self._test_prefix(
                        c,
                        bvd,
                        base_marked,
                        &acc,
                        i,
                        st.range,
                        &tests,
                    )
                }

                st.access_kind = if (qa) => (ChainExpr::AccessKind::Arrow)
                                 else => ChainExpr::AccessKind::Dot
            }

            acc.push(st)
        }

        // A `??` that borrows a last field of type `T?` (`p?.nick ?? ""`)
        // tests that field too and reads its value, as a `?.` after it would.
        var last = acc.size() - 1
        if bo? && self.tu.nullable_inner(self.tu.as_value(acc[last].resolved_type)) != &null {
            self._test_prefix(
                c,
                bvd,
                base_marked,
                &acc,
                acc.size(),
                c->range,
                &tests,
            )
        }

        var then_ty: *Type? = null
        if call == &null || end < c->steps.size() {
            then_ty = acc[last].resolved_type
        }

        var *path? = self._prefix(c, bvd, base_marked, acc, acc.size(), then_ty)

        var *path_ = unwrap!(path)

        var then: *Expr = path_
        if end < c->steps.size() {
            var *rest = self.synth.chain_split(c, end)
            rest->base = path_
            then       = self._safe(rest, call, bo)
            then_ty    = orig->type_
        } else if call != &null {
            // A method callee has no type; a function-pointer field's is
            // the field's own, the one the call was typed through.
            path_->type_ = c->type_
            if c->type_ != &null {
                path_->type_ = acc[acc.size() - 1].resolved_type
            }

            path_->value_category = c->value_category
            path_->expr_flags     = c->expr_flags
            call->callee          = path_
            then                  = call
            then_ty               = call->safe_result
        }

        if end == c->steps.size() {
            then = self._through_hop(then, call)
        }

        var cond: *Expr? = null
        for var i: usize = 0; i < tests.size(); ++i {
            cond = self._and(orig->range, cond, tests[i])
        }

        var *ty? = orig->type_
        if self.tu.is_builtin(ty, BuiltinKind::Void) {
            // A statement: `if c { call }`. The call keeps its own type.
            then->type_ = then_ty
            var *blk = CompoundStmt::create(self.ctx, orig->range)
            var body = self.list_builder<*Stmt>()
            body.push(ExpressionStmt::create(self.ctx, orig->range, then))
            body.freeze_into(&blk->body)
            stmts.push(
                ConditionalStmt::create(self.ctx, orig->range, cond, blk, &null),
            )

            return self.synth.stmt_expr(orig, &stmts, ty)
        }

        then->type_ = then_ty
        var other: *Expr? = &null
        if bo? {
            other = self._borrowed(unwrap!(bo)->rhs, then_ty)
        } else {
            var *none = NullLiteralExpr::create(self.ctx, orig->range, false)
            none->type_          = ty
            none->value_category = Expr::ValueCategory::RValue
            other                = none
        }

        var *ie = IfExpr::create(
            self.ctx,
            orig->range,
            unwrap!(cond),
            then,
            unwrap!(other),
        )

        ie->type_          = ty
        ie->value_category = Expr::ValueCategory::RValue
        if bo? {
            // Both arms are lvalues of the payload: the select is the one
            // it picks.
            ie->value_category = Expr::ValueCategory::LValue
        }

        var *result = ie
        if bvd == &null {
            result->expr_flags = orig->expr_flags
            return result
        }

        stmts.push(ExpressionStmt::create(self.ctx, orig->range, result))
        return self.synth.stmt_expr(orig, &stmts, ty)
    }

    /// `then`, the then-arm of a `?.` / `?->` chain (the call `call`, when
    /// not null), with a member reached through a conversion or a fixed
    /// array's slice view (ChainExpr::Step::hop_type) read from the cast or
    /// the view, as ImplicitConvLowering writes it for a chain with no `?`:
    /// `p?->size()` on a `*[T; 4]?` is `if p? => 4 else null`,
    /// `p?->first()` is `if p? => (*p as [T;]).first() else null`. That
    /// pass left such a chain alone, its receiver being the nullable until
    /// now.
    priv fn _through_hop(self, then: *Expr, call: *CallExpr?) -> *Expr {
        var ic = ImplicitConvLowering(self.sc)
        if call != &null {
            var *lit? = ic.extent_literal(unwrap!(call))
            if lit != &null {
                return unwrap!(lit)
            }

            var *ce? = dyn_cast_if_present<ChainExpr>(unwrap!(call)->callee)
            if self._hops(ce) {
                unwrap!(call)->callee = ic.through_hop(unwrap!(ce))
            }

            return then
        }

        var *ce? = dyn_cast_if_present<ChainExpr>(then)
        if self._hops(ce) {
            return ic.through_hop(unwrap!(ce))
        }

        return then
    }

    /// `c`'s last step is read from a conversion's result or an array's
    /// slice view.
    priv fn _hops(self, c: *ChainExpr?) -> bool {
        return c != &null
            && c->steps.size() > 0
            && c->steps.get(c->steps.size() - 1)->hop_type != &null
    }

    /// A new read of `c`'s base: the bound local, or the name again.
    /// `marked` reads it as the value a `?.` on it proved.
    priv fn _base_read(self, c: *ChainExpr, bvd: *VariableDecl?, marked: bool) -> *Expr? {
        var e: *Expr? = null
        if bvd != &null {
            e = self.synth.use_of(
                bvd,
                unwrap!(c->base)->range,
                Expr::ValueCategory::LValue,
            )
        } else {
            e = self._copy_name(
                cast<NamedIdentExpr>(unwrap!(self.tu.strip_parens(c->base))),
            )
        }

        if marked {
            var *id = cast<NamedIdentExpr>(e)
            var *t? = self.tu.as_value(e->type_)
            id->narrowed_from = t
            e->type_          = self._inner(t)
            e->value_category = Expr::ValueCategory::LValue
        }

        return e
    }

    /// How many steps of `c` run through the first atomic one that a later
    /// `?.` or `?->` would read again; all of them when there is none.
    priv fn _atomic_cut(self, c: *ChainExpr) -> usize {
        for var i: usize = 0; i + 1 < c->steps.size(); ++i {
            if LowerSynth::atomic_type(c->steps.get(i)->resolved_type)
                && self._tests_before(c, c->steps.size(), i + 1) {
                return i + 1
            }
        }

        return c->steps.size()
    }

    /// One of the steps `from` up to `end` of `c` is a `?.` or a `?->`.
    priv fn _tests_before(self, c: *ChainExpr, end: usize, from: usize = 0) -> bool {
        for var i = from; i < end; ++i {
            var ak = c->steps.get(i)->access_kind
            if ak == ChainExpr::AccessKind::QuestionDot
                || ak == ChainExpr::AccessKind::QuestionArrow {
                return true
            }
        }

        return false
    }

    /// `c`'s base and its first `k` steps of `acc` (separators already
    /// made plain, earlier reads marked), as a new chain typed `ty`; the
    /// base alone when `k` is 0.
    priv fn _prefix(self,
                    c:           *ChainExpr,
                    bvd:         *VariableDecl?,
                    base_marked: bool,
                    const acc:   [ChainExpr::Step],
                    k:           usize,
                    ty:          *Type?) -> *Expr? {
        var *base? = self._base_read(c, bvd, base_marked)
        if k == 0 {
            return base
        }

        var end = (acc)[k - 1].range.end
        var *pc = ChainExpr::create(
            self.ctx,
            SourceRange(c->range.start, end),
            base,
        )

        var steps = ListBuilder<ChainExpr::Step>(self.ctx)
        for var i: usize = 0; i < k; ++i {
            steps.push((acc)[i])
        }

        steps.freeze_into(&pc->steps)
        var *pe = pc
        pe->type_          = ty
        pe->value_category = Expr::ValueCategory::LValue
        return pe
    }

    /// Tests `c`'s prefix through `acc[k - 1]`, a `T?`, and marks that
    /// step as the value the test proved, so the reads after it see `T`.
    priv fn _test_prefix(self,
                         c:           *ChainExpr,
                         bvd:         *VariableDecl?,
                         base_marked: bool,
                         acc:         *[ChainExpr::Step],
                         k:           usize,
                         at:          SourceRange,
                         tests:       *[*Expr]) {
        var *held? = (*acc)[k - 1].resolved_type
        tests->push(
            self._test(at, self._prefix(c, bvd, base_marked, *acc, k, held)),
        )

        (*acc)[k - 1].narrowed_from = held
        (*acc)[k - 1].resolved_type = self._inner(held)
    }

    /// `T?` -> `T`, keeping a `const` on the nullable.
    priv fn _inner(self, t: *Type?) -> *Type? {
        var *inner? = self.tu.nullable_inner(t)
        if inner == &null {
            return t
        }

        if canon_has_const(t) {
            return self.sc->types->qualified(inner, QUAL_CONST)
        }

        return inner
    }

    /// # a lifted cast

    /// `x as U?` from a `T?` that CastTyping judged as its value
    /// (TypeCastExpr::null_lift) -> `if x? => <x's value> as U? else null`
    /// (Compiler/Spec/Nullables.md#casts), and `p as unsafe *T` from a
    /// `*T?` -> `if p? => <p's value> as unsafe *T else &null`. The cast
    /// node is kept as the then-arm with the value as its operand, so
    /// OperatorLowering and EmitIR lower the `T as U?` they were told about.
    ///
    /// A `(unsafe *U)?` target of a raw pointer is the exception
    /// (CastTyping rung 2b): C++ converts no other pointer to `Null<U*>`, so
    /// the node casts to `U*`, inside a wrap of its own that makes the `?`,
    /// lifted or not. A `W?` target reached through a constructor of W is
    /// written the same way: the constructor makes the W.
    fn transform_type_cast_expr(self, n: *TypeCastExpr) -> *Expr {
        var *out = ASTWriter<CoalesceLowering>::transform_type_cast_expr(
            self,
            n,
        )

        if n->is_poisoned() || n->type_ == &null || is_null_addr(n->operand) {
            return out
        }

        var *ty   = unwrap!(n->type_)
        var held? = self.tu.nullable_inner(ty)
        var rewrap = held != &null
            && (n->reinterpret && self.tu.is_unsafe_ptr(held) || n->resolved_ctor != &null)
        if !n->null_lift && !rewrap {
            return out
        }

        var lift     = n->null_lift
        var *cast_to = out
        if rewrap {
            var *wrap = TypeCastExpr::create(self.ctx, n->range, out, n->target)

            wrap->type_          = ty
            wrap->value_category = Expr::ValueCategory::RValue
            wrap->nullable_wrap  = true
            wrap->expr_flags     = n->expr_flags
            n->target = unwrap!(held)
            n->type_ = held
            cast_to  = wrap
        }

        if !lift {
            return cast_to
        }

        n->null_lift = false
        var stmts = self.list_builder<*Stmt>()
        var opd   = self._operand(n->operand, &stmts, "cast")
        n->operand = unwrap!(opd.value)
        var raw   = self.tu.nullable_inner(ty) == &null
        var *none = NullLiteralExpr::create(self.ctx, n->range, raw)
        none->type_          = ty
        none->value_category = Expr::ValueCategory::RValue
        var *ie = self._select(n->range, unwrap!(opd.#test), cast_to, none, ty)
        return self._wrap(out, opd, &stmts, ie)
    }

    /// # `unwrap!`

    /// `unwrap!(x)` -> `if x? => x else <abort>` (Compiler/Spec/Nullables.md#unwrap). Not as an
    /// if-expression: C++'s `?:` takes no `void` arm that is not a `throw`,
    /// so the abort is a statement in front of the read:
    ///
    ///   place      `*({ if !x? { unwrap_failed(m, n) }  &x })`   an lvalue
    ///   otherwise  `({ var t = e; if !t? { unwrap_failed(m, n) }  t as T&& })`
    ///
    /// A place is read through its address so the result is the place
    /// itself (`unwrap!(f).v = 4` writes `f`'s payload); anything else is
    /// bound once and its value moved out. A place that cannot be read twice
    /// (`xs[i]`) and holds a payload that cannot be copied is bound once as
    /// itself, `t` above naming it, and expands as a place
    /// (LowerSynth::unwraps_by_binding). `m` is the whole message, built
    /// here: "unwrap!(x) on null at file.k:12:9" and a newline.
    fn transform_unwrap_expr(self, n: *UnwrapExpr) -> *Expr {
        var *out = ASTWriter<CoalesceLowering>::transform_unwrap_expr(self, n)

        if n->is_poisoned()
            || n->type_ == &null
            || is_null_addr(n->operand)
            || n->operand->type_ == &null {
            return out
        }

        var *inner? = self._inner(self.tu.as_value(n->operand->type_))
        var stmts   = self.list_builder<*Stmt>()
        var opd     = CoalesceOperand{}
        var *x?     = self.tu.strip_parens(n->operand)
        if LowerSynth::unwraps_in_place(x) {
            opd.#test = x
            opd.value = self._marked_copy(
                unwrap!(x),
                self.tu.as_value(n->operand->type_),
                inner,
            )
        } else if LowerSynth::unwraps_by_binding(self.sc, x) {
            // The place itself, bound once (`auto&& t = (x)`) and read like a
            // name: a copy of it is what the payload's type does not have.
            var *vd = self.synth.bind(
                n->operand->range,
                "unwrap",
                n->operand->type_,
                x,
                &stmts,
            )

            vd->place_ref = true
            opd.#test = self.synth.use_of(
                vd,
                n->operand->range,
                Expr::ValueCategory::LValue,
            )

            opd.value = self._marked_copy(
                unwrap!(opd.#test),
                self.tu.as_value(n->operand->type_),
                inner,
            )
        } else {
            opd = self._operand(n->operand, &stmts, "unwrap")
        }

        stmts.push(self._abort_unless(n, unwrap!(opd.#test)))

        if opd.decl == &null {
            var *addr = self.synth.addr_of(unwrap!(opd.value))
            stmts.push(ExpressionStmt::create(self.ctx, n->range, addr))
            var *se = self.synth.stmt_expr(n, &stmts, addr->type_)

            var *d = UnaryOperatorExpr::create(
                self.ctx,
                n->range,
                se,
                self.synth.punct(n->range, TokenKind::OpStar),
                UnaryOperatorExpr::Fix::Prefix,
            )

            d->adopt_sema(n)
            d->type_          = inner
            d->value_category = Expr::ValueCategory::LValue
            return d
        }

        stmts.push(ExpressionStmt::create(self.ctx, n->range, opd.value))
        return self.synth.stmt_expr(n, &stmts, canon_unqual(inner))
    }

    /// `if !test? { unwrap_failed("<message>", <len>) }` for `n`.
    priv fn _abort_unless(self, n: *UnwrapExpr, #test: *Expr) -> *Stmt {
        // The message, whole: the expression as written and where it is.
        var at = n->range
        var text = f"{self.ctx->get_spelling(at)} on null at {self.ctx->sm->program_location(at.start)}"
        var *call = self.synth.crash_call(at, text, "CoalesceLowering")
        return self.synth.crash_if(at, self._absent(at, #test), call)
    }

    /// # the shared pieces

    /// `e`, a nullable, made readable twice: a place is read again (a
    /// fresh node per use), anything else is bound to a `__kairo_<hint>K`
    /// local first and its value moved out.
    priv fn _operand(self,
                     e:          *Expr,
                     stmts:      *ListBuilder<*Stmt>,
                     const hint: string) -> CoalesceOperand {
        var out     = CoalesceOperand{}
        var *nt?    = self.tu.as_value(e->type_)
        var *inner? = self.tu.nullable_inner(nt)
        var *x?     = self.tu.strip_parens(e)
        if LowerSynth::rereadable_place(x) {
            out.#test = x
            out.value = self._marked_copy(unwrap!(x), nt, inner)
            return out
        }

        var *vd = self.synth.bind(e->range, hint, nt, e, stmts)
        out.decl  = vd
        out.#test = self.synth.use_of(vd, e->range, Expr::ValueCategory::LValue)
        var *use = self._marked_copy(
            self.synth.use_of(vd, e->range, Expr::ValueCategory::LValue),
            nt,
            inner,
        )

        // The local is this expansion's own: its value moves out.
        vd->handed_on = true
        var *mv = TypeCastExpr::create(
            self.ctx,
            e->range,
            use,
            self.sc->types->cxx_rref(canon_unqual(inner)),
        )

        mv->type_          = canon_unqual(inner)
        mv->value_category = Expr::ValueCategory::RValue
        out.value          = mv
        return out
    }

    /// A NEW read of the place `x` (a name, a pure field path or `*` on one), marked
    /// as the nullness analysis marks a proven read: typed `inner`, its
    /// `T?` in narrowed_from (on the name, or on the chain's last step).
    priv fn _marked_copy(self, x: *Expr, nt: *Type?, inner: *Type?) -> *Expr {
        if isa<NamedIdentExpr>(x) {
            var *src = cast<NamedIdentExpr>(x)
            var *id  = NamedIdentExpr::create(self.ctx, x->range, src->name)

            id->resolved_decl = src->resolved_decl
            id->adopt_sema(x)
            id->narrowed_from  = nt
            id->type_          = inner
            id->value_category = Expr::ValueCategory::LValue
            return id
        }

        if isa<UnaryOperatorExpr>(x) {
            var *p = unwrap!(self.tu.strip_parens(cast<UnaryOperatorExpr>(x)->operand))
            // `p` may be a proven read itself: its mark goes with it
            var held: *Type? = null
            if isa<NamedIdentExpr>(p) {
                held = cast<NamedIdentExpr>(p)->narrowed_from
            } else {
                var *pc = cast<ChainExpr>(p)
                held = pc->steps.get(pc->steps.size() - 1)->narrowed_from
            }

            var *d = self.synth.deref(
                x->range,
                self._marked_copy(p, held, p->type_),
                inner,
            )

            cast<UnaryOperatorExpr>(d)->narrowed_from = nt
            return d
        }

        var *c     = cast<ChainExpr>(x)
        var *base? = c->base
        if base != &null && isa_and_present<NamedIdentExpr>(self.tu.strip_parens(base)) {
            base = self._copy_name(
                cast<NamedIdentExpr>(unwrap!(self.tu.strip_parens(base))),
            )
        }

        var *cc   = ChainExpr::create(self.ctx, x->range, base)
        var steps = ListBuilder<ChainExpr::Step>(self.ctx)
        for var i: usize = 0; i < c->steps.size(); ++i {
            var st = *c->steps.get(i)
            if i + 1 == c->steps.size() {
                st.narrowed_from = nt
                st.resolved_type = inner
            }

            steps.push(st)
        }

        steps.freeze_into(&cc->steps)
        cc->variant_decl = c->variant_decl
        var *ce = cc
        ce->adopt_sema(x)
        ce->type_          = inner
        ce->value_category = Expr::ValueCategory::LValue
        return ce
    }

    /// One more node naming what `n` names.
    priv fn _copy_name(self, n: *NamedIdentExpr) -> *Expr {
        var *id = NamedIdentExpr::create(self.ctx, n->range, n->name)
        id->resolved_decl = n->resolved_decl
        id->narrowed_from = n->narrowed_from
        var *e = id
        e->adopt_sema(n)
        return e
    }

    /// `test?`: the null test NullTestLowering lowers, typed as the typer
    /// types it (bool, no user operator).
    priv fn _test(self, at: SourceRange, operand: *Expr?) -> *Expr {
        var *q = UnaryOperatorExpr::create(
            self.ctx,
            at,
            unwrap!(operand),
            self.synth.punct(at, TokenKind::OpQuestion),
            UnaryOperatorExpr::Fix::Postfix,
        )

        q->type_          = self.sc->builtin(BuiltinKind::Bool)
        q->value_category = Expr::ValueCategory::RValue
        return q
    }

    /// `if test? => then else other`, typed `ty`.
    priv fn _select(self,
                    at:    SourceRange,
                    #test: *Expr,
                    then:  *Expr?,
                    other: *Expr?,
                    ty:    *Type?) -> *Expr {
        var *ie = IfExpr::create(
            self.ctx,
            at,
            self._test(at, #test),
            unwrap!(then),
            unwrap!(other),
        )

        ie->type_          = ty
        ie->value_category = Expr::ValueCategory::RValue
        return ie
    }

    /// `e` in place of `orig`: alone when the operand was a place, else
    /// after the local it was bound to, as a statement expression.
    priv fn _wrap(self,
                  orig:  *Expr,
                  opd:   CoalesceOperand,
                  stmts: *ListBuilder<*Stmt>,
                  e:     *Expr) -> *Expr {
        if opd.decl == &null {
            e->expr_flags = orig->expr_flags
            return e
        }

        stmts->push(ExpressionStmt::create(self.ctx, orig->range, e))
        return self.synth.stmt_expr(orig, &*stmts, e->type_)
    }
}
