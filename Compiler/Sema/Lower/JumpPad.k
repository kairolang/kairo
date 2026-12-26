/// --- The Kairo Project ------------------------- Sema/Lower/JumpPad.k --- ///
///
/// A jump out of an expression that holds temporaries goes by way of a
/// label ahead of the statement.
///
///   \detail
///       { S; L:; }          S holds f(T(), ({ .. jump L; .. }))
///
///     becomes
///
///       { if false { pad:; jump L } S'; L:; }      S' jumps to pad
///
///     The jump leaves the expression, and ends its temporaries, on the way
///     to a label the backend has already placed; from the pad on it is a
///     jump between two statements. `return`, `break` and `continue`
///     without a label have a place of that kind by themselves.
///
///     The pad stands in the list that holds L, right before the statement
///     the jump is in, so the jump on to L passes the declarations the
///     jump passed itself, and no other. What codegen declares for the
///     statement alone has to stay in a block with it (EmitIR::emit).
///
///   \par Which jumps
///     L stands after the statement in a list around the jump, and an
///     expression between that list and the jump can hold a temporary: it
///     is not one of the few PlainScan knows to make none. A temporary with
///     nothing to end counts, its storage ends. An expression that is a
///     block (`({ .. })`) holds none of its own: its locals end with it.
///     Every other jump stays as it is, and so does one that stops an
///     `eval for` copy, which is no goto (JumpIntrinsicStmt::ef_leave).
///
///   Phase: LOWER, after RuntimeArrayLowering: every operand is where
///   codegen renders it. After PurityInference, to which a label is a loop.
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

import AST::ExprFacts::strip_parens
import AST::Node::Base::{
    Expr,
    Stmt,
}
import AST::Node::CanonicalNodes::canon_unqual
import AST::Node::Casting::{
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::FunctionDecl
import AST::Node::Expressions::{
    AssignOperatorExpr,
    CallExpr,
    ClosureExpr,
    ParenExpr,
    StmtExpr,
    TypeCastExpr,
    UnsafeExpr,
}
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    ChainExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::{
    CompoundStmt,
    ConditionalStmt,
    ExpressionStmt,
    JumpIntrinsicStmt,
    LabelIntrinsicStmt,
}
import AST::Node::Types::CXXRValueRefType
import AST::Visitor::ASTWriter::ListBuilder
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Location::SourceRange::SourceRange
import Sema::Check::EffectPropagation::panic_callee_fn
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Token::Token::Token
import Token::TokenKind::TokenKind

/// Whether an expression is one that makes no temporary. The kinds listed
/// are the plain ones: a name, a field, an integer, a scalar assignment, a
/// block's value and a call that takes scalars by value. Anything else is
/// not plain, whatever its type: codegen prints a float `as` an integer,
/// or a `<=>`, as a call on a closure object. A call or a block inside the
/// expression whose value is no scalar is a temporary itself, also when
/// only a field of it is read.
class PlainScan derives RecursiveASTVisitor<PlainScan> {
    pub var  plain:  bool        = true
    priv var _synth: *LowerSynth
    priv var _whole: *Expr?             ///< its value goes to what the expression is for.

    fn PlainScan(self, synth: *LowerSynth, whole: *Expr) {
        self._synth = synth
        self._whole = strip_parens(whole)
    }

    /// The value of `n`, a call or a block, is no temporary.
    priv fn _no_temp(self, n: *Expr) -> bool {
        return self._is(
            n == self._whole || self._synth->is_scalar(canon_unqual(n->type_)),
        )
    }

    priv fn _is(self, ok: bool) -> bool {
        if !ok {
            self.plain = false
            self.stop  = true
        }

        return ok
    }

    fn visit_expr(self, n: *Expr) -> bool {
        return self._is(
            isa<NamedIdentExpr>(n)
                || isa<ChainExpr>(n)
                || isa<IntegerLiteralExpr>(n)
                || isa<BooleanLiteralExpr>(n)
                || isa<ParenExpr>(n)
                || isa<UnsafeExpr>(n)
                || isa<StmtExpr>(n)
                || isa<AssignOperatorExpr>(n)
                || isa<TypeCastExpr>(n)
                || isa<CallExpr>(n),
        )
    }

    /// A field path is a place, also where its type is a class: the `a.b`
    /// that `a.b.c` reads from makes no object.
    fn visit_chain_expr(self, n: *ChainExpr) -> bool {
        return self._is(
            self._synth->is_scalar(canon_unqual(n->type_))
                || LowerSynth::field_steps(n, n->steps.size(), false),
        )
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        return self._is(
            n->op_token.kind == TokenKind::OpEqual
                && self._synth->is_scalar(canon_unqual(n->lhs->type_)),
        )
    }

    /// Only the move out of a place (LowerSynth::rref).
    fn visit_type_cast_expr(self, n: *TypeCastExpr) -> bool {
        return self._is(
            isa_and_present<CXXRValueRefType>(canon_unqual(n->type_)),
        )
    }

    fn visit_call_expr(self, n: *CallExpr) -> bool {
        if !self._no_temp(n) {
            return false
        }

        var *f? = panic_callee_fn(n)
        if f == &null || !isa_and_present<NamedIdentExpr>(strip_parens(n->callee)) {
            return self._is(false)
        }

        // A C++ default the call leaves out can make a temporary of its own,
        // and codegen makes a `lane_adapt` call in a closure object.
        if n->lane_adapt || n->args.size() != f->params.size() {
            return self._is(false)
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if p->type_ == &null
                || p->is_const
                || p->is_pack
                || p->is_inout()
                || !self._synth->is_scalar(canon_unqual(unwrap!(p->type_)->canonical))
                || !self._synth->is_scalar(canon_unqual(n->args[i]->type_)) {
                return self._is(false)
            }
        }

        return true
    }

    /// Its statements are whole expressions of their own; the last is its
    /// value.
    fn traverse_stmt_expr(self, n: *StmtExpr) -> *StmtExpr {
        if !self._no_temp(n) {
            return n
        }

        var k = n->body->body.size()
        if k > 0 {
            var *last? = dyn_cast_if_present<ExpressionStmt>(
                n->body->body[k - 1],
            )

            if last != &null {
                self.dispatch_expr(last->expr)
            }
        }

        return n
    }
}

/// The label `pad` ahead of a statement, and the label `to` it jumps on to.
pub struct JumpPad {
    var to:  Token
    var pad: Token
}

/// A statement list being walked.
pub struct JumpList {
    var block: *CompoundStmt
    var at:    usize         ///< the statement being walked.
    var roots: usize         ///< the expressions open around the list.
    var pads:  [JumpPad]     ///< the ones `at` needs.
}

pub class JumpPadLowering derives RecursiveASTVisitor<JumpPadLowering> {
    pub var  sc:     *SemaContext
    priv var synth:  LowerSynth
    priv var _lists: [JumpList]       ///< innermost last.
    priv var _floor: usize        = 0 ///< the first list of the function or closure being walked.
    /// The whole expressions around the walk, outermost first: a
    /// statement's, a declaration's, a block's last value.
    priv var _roots:   [*Expr]
    priv var _in_expr: bool    = false

    fn JumpPadLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.synth = LowerSynth(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::JumpPad)
        if self.sc->tu == &null || !self.sc->jumps_ahead {
            return
        }

        RecursiveASTVisitor<JumpPadLowering>::run(self, self.sc->tu)
    }

    fn traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        var floor = self._floor
        var in_e  = self._in_expr
        self._floor   = self._lists.size()
        self._in_expr = false
        RecursiveASTVisitor<JumpPadLowering>::traverse_function_decl(self, n)
        self._floor   = floor
        self._in_expr = in_e
        return n
    }

    fn traverse_closure_expr(self, n: *ClosureExpr) -> *ClosureExpr {
        var floor = self._floor
        self._floor = self._lists.size()
        RecursiveASTVisitor<JumpPadLowering>::traverse_closure_expr(self, n)
        self._floor = floor
        return n
    }

    /// An expression met outside one is a whole expression.
    fn dispatch_expr(self, e: *Expr?) -> *Expr? {
        if self._in_expr || e == &null {
            return RecursiveASTVisitor<JumpPadLowering>::dispatch_expr(self, e)
        }

        self._in_expr = true
        self._roots.push(unwrap!(e))
        var *r? = RecursiveASTVisitor<JumpPadLowering>::dispatch_expr(self, e)
        self._roots.pop()
        self._in_expr = false
        return r
    }

    fn traverse_compound_stmt(self, n: *CompoundStmt) -> *CompoundStmt {
        var in_e = self._in_expr
        self._in_expr = false
        var k = self._lists.size()
        self._lists.push(
            JumpList { block: n, at: 0, roots: self._roots.size(), pads: [] },
        )

        var lb     = ListBuilder<*Stmt>(self.sc->ctx)
        var padded = false
        for var i: usize = 0; i < n->body.size(); ++i {
            var *s = n->body[i]
            self._lists[k].at = i
            self.dispatch_stmt(s)
            for var p: usize = 0; p < self._lists[k].pads.size(); ++p {
                lb.push(self._pad(s->range, self._lists[k].pads[p]))
                padded = true
            }

            self._lists[k].pads.clear()
            lb.push(s)
        }

        self._lists.pop()
        self._in_expr = in_e
        if padded {
            lb.freeze_into(&n->body)
        }

        return n
    }

    fn visit_jump_intrinsic_stmt(self, n: *JumpIntrinsicStmt) -> bool {
        if n->ef_leave {
            return true
        }

        var i = self._lists.size()
        while i > self._floor {
            i -= 1
            if !self._ahead(i, n->target) {
                continue
            }

            if self._may_hold_temp(self._lists[i].roots) {
                n->target = self._pad_for(i, n->target)
            }

            break
        }

        return true
    }

    /// # helpers

    /// `to` stands after the walked statement of list `k`.
    priv fn _ahead(self, k: usize, to: Token) -> bool {
        var *b   = self._lists[k].block
        var name = self.sc->ctx->get_spelling(to)
        for var i = self._lists[k].at + 1; i < b->body.size(); ++i {
            var *l? = dyn_cast_if_present<LabelIntrinsicStmt>(b->body[i])
            if l != &null && self.sc->ctx->get_spelling(l->name) == name {
                return true
            }
        }

        return false
    }

    /// One of the whole expressions from `from` on may hold a temporary.
    priv fn _may_hold_temp(self, from: usize) -> bool {
        for var i = from; i < self._roots.size(); ++i {
            if isa_and_present<StmtExpr>(strip_parens(self._roots[i])) {
                continue
            }

            var scan = PlainScan(&self.synth, self._roots[i])
            scan.dispatch_expr(self._roots[i])
            if !scan.plain {
                return true
            }
        }

        return false
    }

    /// The pad to `to` ahead of the walked statement of list `k`, one for
    /// all of its jumps there.
    priv fn _pad_for(self, k: usize, to: Token) -> Token {
        var name = self.sc->ctx->get_spelling(to)
        for var i: usize = 0; i < self._lists[k].pads.size(); ++i {
            if self.sc->ctx->get_spelling(self._lists[k].pads[i].to) == name {
                return self._lists[k].pads[i].pad
            }
        }

        var p = JumpPad { to: to, pad: self.synth.fresh(to.range, "pad") }
        self._lists[k].pads.push(p)
        return p.pad
    }

    /// `if false { pad:; jump to }`: entered by the jumps to it alone.
    priv fn _pad(self, at: SourceRange, p: JumpPad) -> *Stmt {
        var *ctx           = self.sc->ctx
        var stmts: [*Stmt]
        stmts.push(LabelIntrinsicStmt::create(ctx, at, p.pad))
        stmts.push(JumpIntrinsicStmt::create(ctx, at, p.to))
        return ConditionalStmt::create(
            ctx,
            at,
            self.synth.bool_literal(at, false),
            self.synth.block(at, stmts),
            &null,
        )
    }
}
