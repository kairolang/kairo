/// --- The Kairo Project ---------------------------- Sema/Lower/Unit.k --- ///
///
/// `void` as a value.
///
///   \detail
///     `void` has one value, written `()`. A `void` local or parameter is the
///     unit class in the backend (Speller::is_unit), and `()` its value. A
///     `void` call still yields C++'s `void`, so where its value is used the
///     unit follows the call:
///
///       var x = f()      ->  var x = ({ f(); () })
///       g(f())           ->  g(({ f(); () }))
///
///     A call that is a whole statement, or the value of a `return`, stays
///     as written: C++ takes `void` there. A function that returns `void`
///     returns nothing in the backend, so a returned unit that is a name or
///     `()` is dropped (`return ()` -> `return`); reading either has no
///     effect.
///
///     A statement that reads the unit with no effect, `()` or the name of a
///     `void` local or parameter, is dropped: the backend would flag the
///     discarded value. The last statement of a statement expression is its
///     value, so it stays.
///
///     A `void` parameter's default is taken whole too: CallLowering moves
///     it into the value of its thunk's `return` and mints the thunk and its
///     call after this pass, so it applies the two rules above to them
///     (drop_unit_return, unit_after).
///
///   Phase: LOWER, right after CopyMoveLowering, whose `T&&` casts sit on
///   argument nodes this pass keeps in place; before every pass that
///   rebuilds bodies (panics, finally, tuples, calls, sequencing), so each
///   of them meets a `void` value only as a name, `()` or a statement
///   expression.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::Casting::{
    cast,
    isa,
}
import AST::Node::Declarations::{
    FunctionDecl,
    ParamDecl,
}
import AST::Node::Expressions::{
    CallExpr,
    ClosureExpr,
    ParenExpr,
    StmtExpr,
    TupleLiteralExpr,
    UnsafeExpr,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::Node::Statements::{
    ExpressionStmt,
    ReturnStmt,
}
import AST::Visitor::ASTWriter::ASTWriter
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr

pub class UnitLowering derives ASTWriter<UnitLowering> {
    pub var  sc:    *SemaContext
    priv var tu:    TypeUtil
    priv var synth: LowerSynth
    /// The expression a statement or a `return` takes whole, while its
    /// subtree is rewritten: C++ takes a `void` call there as it is.
    priv var _top: *Expr? = null
    /// The last statement of the statement expression being rewritten: its
    /// value, never dropped.
    priv var _tail: *Stmt? = null
    /// The declared return type of the function or closure being rewritten,
    /// null when none or inferred.
    priv var _ret: *Type? = null

    fn UnitLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.tu    = TypeUtil(sc)
        self.synth = LowerSynth(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::Unit)
        if self.sc->tu == &null {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<UnitLowering>::run(self, run_tu)
    }

    fn transform_expression_stmt(self, n: *ExpressionStmt) -> [*Stmt] {
        if n != self._tail && !is_null_addr(n->expr) && self._unit_read(n->expr) {
            var none: [*Stmt]
            return none
        }

        self._top = self._whole(n->expr)
        return ASTWriter<UnitLowering>::transform_expression_stmt(self, n)
    }

    fn transform_stmt_expr(self, n: *StmtExpr) -> *Expr {
        var *saved? = self._tail
        self._tail = &null
        if !is_null_addr(n->body) && n->body->body.size() > 0 {
            self._tail = n->body->body[n->body->body.size() - 1]
        }

        var *out = ASTWriter<UnitLowering>::transform_stmt_expr(self, n)
        self._tail = saved
        return out
    }

    fn transform_return_stmt(self, n: *ReturnStmt) -> [*Stmt] {
        self._top = self._whole(n->value)
        var out = ASTWriter<UnitLowering>::transform_return_stmt(self, n)
        self.drop_unit_return(n)
        return out
    }

    fn transform_function_decl(self, n: *FunctionDecl) -> [*Decl] {
        var *saved? = self._ret
        self._ret = n->return_type
        var out = ASTWriter<UnitLowering>::transform_function_decl(self, n)
        self._ret = saved
        return out
    }

    fn transform_closure_expr(self, n: *ClosureExpr) -> *Expr {
        var *saved? = self._ret
        self._ret = n->return_type
        var *out = ASTWriter<UnitLowering>::transform_closure_expr(self, n)
        self._ret = saved
        return out
    }

    fn transform_param_decl(self, n: *ParamDecl) -> [*Decl] {
        if n->default_val != &null && self.tu.is_void(self.tu.param_value_type(n)) {
            self._top = self._whole(n->default_val)
        }

        return ASTWriter<UnitLowering>::transform_param_decl(self, n)
    }

    fn transform_call_expr(self, n: *CallExpr) -> *Expr {
        // Read before the children: a closure among them resets _top.
        var top  = (n) == self._top
        var *out = ASTWriter<UnitLowering>::transform_call_expr(self, n)
        if top || n->is_poisoned() || !self.tu.is_void(n->type_) {
            return out
        }

        return self.unit_after(out)
    }

    /// `return ()` or `return u` (`u` a `void` local) -> `return`, in what
    /// returns `void`: a `void?` or a `T` at `void` returns the unit.
    pub fn drop_unit_return(self, n: *ReturnStmt) {
        if n->value != &null
            && self._returns_void()
            && self._unit_read(unwrap!(n->value)) {
            n->value = &null
        }
    }

    /// The function being rewritten returns C++ `void`: it declares no
    /// return type or `void`, written (a type node, canonical once typed)
    /// or synthesized.
    priv fn _returns_void(self) -> bool {
        if self._ret == &null {
            return true
        }

        var *c? = unwrap!(self._ret)->canonical
        return self.tu.is_void(if (c != &null) => (c) else => self._ret)
    }

    /// `({ call; () })`: a `void` call whose value is used.
    pub fn unit_after(self, call: *Expr) -> *Expr {
        var stmts = self.list_builder<*Stmt>()
        stmts.push(ExpressionStmt::create(self.ctx, call->range, call))
        stmts.push(
            ExpressionStmt::create(
                self.ctx,
                call->range,
                self.synth.unit(call->range),
            ),
        )

        var *se = self.synth.stmt_expr(call, &stmts, call->type_)
        cast<StmtExpr>(se)->unit_after = true
        return se
    }

    /// What a statement takes whole through `(...)` and `unsafe`: neither
    /// makes a value of a `void` call (`unsafe drop(p)` stays a statement,
    /// or the unit after it is a value clang reports as unused).
    priv fn _whole(self, e_in: *Expr?) -> *Expr? {
        var *e? = e_in
        while e != &null {
            var *x = unwrap!(e)
            if isa<ParenExpr>(x) {
                e = cast<ParenExpr>(x)->inner
            } else if isa<UnsafeExpr>(x) {
                e = cast<UnsafeExpr>(x)->operand
            } else {
                break
            }
        }

        return e
    }

    /// `e` is the unit value read with no effect: `()`, or a name of a
    /// `void` local or parameter.
    priv fn _unit_read(self, e_in: *Expr) -> bool {
        var *e? = self.tu.strip_parens(e_in)
        if e == &null {
            return false
        }

        var *x = unwrap!(e)
        return self.tu.is_void(x->type_) && (isa<TupleLiteralExpr>(x) || isa<NamedIdentExpr>(x))
    }
}
