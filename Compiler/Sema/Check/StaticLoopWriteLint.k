/// --- The Kairo Project ------------------ Sema/Check/StaticLoopWriteLint.k --- ///
///
/// Remark when a loop writes a module static (OPT004R).
///
///   \detail
///     LLVM cannot keep a `static` in a register across iterations or sink
///     its stores out of the loop, since another thread may read it. A loop
///     that counts into one stays scalar where a local counter vectorises:
///
///         static fails: i32 = 0
///         for var i = 0; i < n; ++i {
///             if bad(i) { fails += 1 }    // OPT004R
///         }
///
///     Only a direct write counts: an assignment, a compound assignment, `++`
///     or `--` whose target is the static's name, in the loop body. A write
///     through a call is not followed, and nothing says the loop would have
///     vectorised. One remark per outermost loop, on its first write. Not
///     reported for a const or thread static, a write inside a closure, or
///     library code.
///
///   Phase: CHECK (after ExprTyper; reads resolved decls)
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::ExprFacts::strip_parens
import AST::Node::Base::Expr
import AST::Node::CanonicalNodes::canon_has_atomic
import AST::Node::Casting::dyn_cast_if_present
import AST::Node::Declarations::VariableDecl
import AST::Node::Expressions::{
    AssignOperatorExpr,
    ClosureExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::Node::Statements::{
    IndexedForStmt,
    LoopStmt,
    RangedForStmt,
    WhileLoopStmt,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Registry::DiagID
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// Reports once per outermost loop; the loops and closures only keep the
/// depth counts.
pub class StaticLoopWriteLint derives RecursiveASTVisitor<StaticLoopWriteLint> {
    pub var  sc:        *SemaContext
    priv var _loop:     i32          = 0
    priv var _closure:  i32          = 0
    priv var _reported: bool         = false

    fn StaticLoopWriteLint(self, sc: *SemaContext) {
        self.sc = sc
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::TypesResolved)
        var *tu? = self.sc->tu
        if tu == &null || self.sc->in_library() {
            return
        }

        if tu->program == &null {
            return
        }

        self.run(tu)
    }

    /// `e` names a non-const, non-thread static: the write the remark is about.
    /// Not an atomic one: other threads read it while the loop runs.
    priv fn _shared_static(self, e: *Expr) -> *VariableDecl? {
        var *ni? = dyn_cast_if_present<NamedIdentExpr>(strip_parens(e))
        if ni == &null {
            return null
        }

        var *v? = dyn_cast_if_present<VariableDecl>(ni->resolved_decl)
        if v == &null || !unwrap!(v)->is_static() || unwrap!(v)->is_const() || unwrap!(v)->is_thread {
            return null
        }

        if v->type_ != &null && canon_has_atomic(unwrap!(v->type_)->canonical) {
            return null
        }

        return v
    }

    priv fn _write(self, target: *Expr) {
        if self._loop == 0 || self._closure > 0 || self._reported {
            return
        }

        var *v? = self._shared_static(target)
        if v == &null {
            return
        }

        self._reported = true
        var nm = self.sc->ctx->get_spelling(unwrap!(v)->name.range)
        var b = self.sc->diag->report(
            DiagID::OPT004R,
            target->range.start,
            f"this loop writes the static '{nm}'; LLVM cannot keep it in a register or vectorise the loop",
        )

        b.first(
            target->range,
            "a local counter, stored to the static after the loop, vectorises",
        )

        b.emit()
    }

    fn traverse_assign_operator_expr(self, n: *AssignOperatorExpr) -> *AssignOperatorExpr {
        self._write(n->lhs)
        return RecursiveASTVisitor<StaticLoopWriteLint>::traverse_assign_operator_expr(
            self,
            n,
        )
    }

    fn traverse_unary_operator_expr(self, n: *UnaryOperatorExpr) -> *UnaryOperatorExpr {
        if n->op_token.kind == TokenKind::OpPlusPlus
            || n->op_token.kind == TokenKind::OpMinusMinus {
            self._write(n->operand)
        }

        return RecursiveASTVisitor<StaticLoopWriteLint>::traverse_unary_operator_expr(
            self,
            n,
        )
    }

    fn traverse_closure_expr(self, n: *ClosureExpr) -> *ClosureExpr {
        ++self._closure
        var *out = RecursiveASTVisitor<StaticLoopWriteLint>::traverse_closure_expr(
            self,
            n,
        )

        --self._closure
        return out
    }

    fn traverse_while_loop_stmt(self, n: *WhileLoopStmt) -> *WhileLoopStmt {
        self._enter()
        var *out = RecursiveASTVisitor<StaticLoopWriteLint>::traverse_while_loop_stmt(
            self,
            n,
        )

        self._leave()
        return out
    }

    fn traverse_loop_stmt(self, n: *LoopStmt) -> *LoopStmt {
        self._enter()
        var *out = RecursiveASTVisitor<StaticLoopWriteLint>::traverse_loop_stmt(
            self,
            n,
        )

        self._leave()
        return out
    }

    fn traverse_ranged_for_stmt(self, n: *RangedForStmt) -> *RangedForStmt {
        self._enter()
        var *out = RecursiveASTVisitor<StaticLoopWriteLint>::traverse_ranged_for_stmt(
            self,
            n,
        )

        self._leave()
        return out
    }

    fn traverse_indexed_for_stmt(self, n: *IndexedForStmt) -> *IndexedForStmt {
        self._enter()
        var *out = RecursiveASTVisitor<StaticLoopWriteLint>::traverse_indexed_for_stmt(
            self,
            n,
        )

        self._leave()
        return out
    }

    priv fn _enter(self) {
        if self._loop == 0 {
            self._reported = false
        }

        ++self._loop
    }

    priv fn _leave(self) {
        --self._loop
    }
}
