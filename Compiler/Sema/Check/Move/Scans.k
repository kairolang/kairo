/// --- The Kairo Project ---------------------- Sema/Check/Move/Scans.k --- ///
///
///   The small visitors MoveCheck runs over a statement or an expression: the
///   writes to plain binders whose mode each instance decides (BinderWriteScan,
///   also read by ArrayIndex), whether a statement assigns a binding whole
///   (WholeAssignScan, for delayed initialization) and whether an expression
///   names a binding (NameScan).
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

import AST::Node::Base::{
    Decl,
    Expr,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::FunctionDecl
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Statements
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Token::TokenKind::TokenKind

/// The writes in a generic body to its plain binders whose mode each
/// instance decides (VariableDecl::borrow_inst): an assignment or compound
/// assignment to the binder or a part of it, `++` / `--`, its address taken
/// for writing (`&x`, an `@inout` marker), and a call of a method that is
/// not `const` on it. An instance that cannot copy the binder's type binds
/// it read-only, so each of these is an error there
/// (ConformanceChecking::_check_reuse).
pub class BinderWriteScan derives RecursiveASTVisitor<BinderWriteScan> {
    pub var binders: [*Decl]
    pub var sites:   [*Expr]
    pub var of:      [*Decl]

    fn BinderWriteScan(self) { }

    /// The binder of `binders` that `e`, a place, is rooted at: `x`,
    /// `x.f`, `x[i]`, parens aside.
    priv fn _root(self, e: *Expr?) -> *Decl? {
        var *x? = e
        while x != &null {
            if isa<Expressions::ParenExpr>(x) {
                x = cast<Expressions::ParenExpr>(x)->inner
            } else if isa<ChainExpr>(x) {
                x = cast<ChainExpr>(x)->base
            } else if isa<Expressions::SubscriptExpr>(x) {
                x = cast<Expressions::SubscriptExpr>(x)->base
            } else {
                break
            }
        }

        if x == &null || !isa<NamedIdentExpr>(x) {
            return &null
        }

        var *d? = cast<NamedIdentExpr>(x)->resolved_decl
        for var i: usize = 0; i < self.binders.size(); ++i {
            if self.binders[i] == d {
                return d
            }
        }

        return &null
    }

    priv fn _note(self, site: *Expr, place: *Expr?) {
        var *d? = self._root(place)
        if d != &null {
            self.sites.push(site)
            self.of.push(d)
        }
    }

    fn visit_assign_operator_expr(self, n: *Expressions::AssignOperatorExpr) -> bool {
        self._note(n, n->lhs)
        return true
    }

    fn visit_unary_operator_expr(self, n: *Expressions::UnaryOperatorExpr) -> bool {
        var k = n->op_token.kind
        if k == TokenKind::OpPlusPlus
            || k == TokenKind::OpMinusMinus
            || k == TokenKind::OpAmp && !n->const_addr {
            self._note(n, n->operand)
        }

        return true
    }

    fn visit_call_expr(self, n: *Expressions::CallExpr) -> bool {
        var *c? = dyn_cast<ChainExpr>(n->callee)
        if c == &null || c->steps.size() == 0 {
            return true
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(
            c->steps.get(c->steps.size() - 1)->resolved_decl,
        )

        if f != &null && f->mutates_receiver() {
            self._note(n, c->base)
        }

        return true
    }
}

/// Whether a statement assigns the whole of one binding anywhere inside
/// it (`x = e`, a closure's body included), and whether the binding can
/// then start with no object (MoveCheck::_delays_init). Not when one of
/// those assignments stands in a `finally` body, which FinallyLowering
/// moves into a record's destructor, where the local is reached through a
/// pointer and cannot be built in place; nor when one writes the name in
/// parentheses (`(x) = e`), which EmitIR does not build in place.
pub class WholeAssignScan derives RecursiveASTVisitor<WholeAssignScan> {
    pub var  d:       *Decl? = null
    pub var  found:   bool   = false
    pub var  refused: bool   = false
    priv var _fin:    usize  = 0

    fn WholeAssignScan(self) { }

    fn traverse_finally_stmt(self, n: *Statements::FinallyStmt) -> *Statements::FinallyStmt {
        self._fin += 1
        var out = RecursiveASTVisitor<WholeAssignScan>::traverse_finally_stmt(
            self,
            n,
        )

        self._fin -= 1
        return out
    }

    fn visit_assign_operator_expr(self, n: *Expressions::AssignOperatorExpr) -> bool {
        if n->op_token.kind != TokenKind::OpEqual {
            return true
        }

        var *x? = n->lhs
        while x != &null && isa<Expressions::ParenExpr>(x) {
            x = cast<Expressions::ParenExpr>(x)->inner
        }

        if x != &null
            && isa<NamedIdentExpr>(x)
            && cast<NamedIdentExpr>(x)->resolved_decl == self.d {
            self.found = true
            if self._fin > 0 || x != n->lhs {
                self.refused = true
            }
        }

        return true
    }
}

/// Whether an expression names one binding anywhere inside it.
pub class NameScan derives RecursiveASTVisitor<NameScan> {
    pub var d:     *Decl? = null
    pub var found: bool   = false

    fn NameScan(self) { }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if n->resolved_decl == self.d {
            self.found = true
        }

        return true
    }
}
