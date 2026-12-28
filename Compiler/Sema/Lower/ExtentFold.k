/// --- The Kairo Project ---------------------- Sema/Lower/ExtentFold.k --- ///
///
/// A runtime array local whose extent Sema knows gets fixed storage.
///
///   \detail
///     `const C = 4` then `var a: [u8; C]`: the type is a runtime array (a
///     `const` is no compile-time value), but the length is 4 on every run.
///     clang does not fold the fit check and the dynamic allocation of such
///     a declaration, so Sema does: VariableDecl::rt_folded / rt_fold, and
///     RuntimeArrayLowering gives the array fixed storage with no room check and a
///     constant length.
///
///     Known means ConstEval folds the extent: literals, `const` and `eval`
///     names with constant initializers, and expressions over them. A local
///     `var` counts too when every mention of it in its function is known to
///     be a read (BinderWriteScan::only_reads): ConstEval reads it as a
///     constant (ConstEval::frozen). A negative or overflowing value is not folded:
///     the run-time check stops the program as it would without the fold.
///     Neither is a value read from a volatile variable, `const` or not: the
///     program reads it where the declaration runs (ConstEval::reads_volatile).
///
///     The fold decides storage only. The type stays the runtime array, so
///     what binds, converts and is checked is the same with or without it,
///     and a constant index past a folded extent is no compile-time error:
///     a fold never changes whether a program compiles.
///
///     The same walk gives OPT005R on a runtime array declared in a loop body
///     and not folded: it is allocated once per iteration. A closure's or
///     nested function's body is in no loop of the function around it, and
///     library code gets no remark.
///
///   Phase: LOWER, first: reads the typed tree as the user wrote it, writes
///   only the two VariableDecl facts.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::DeclFacts::{
    is_global_storage,
    peel_ref,
}
import AST::ExprFacts::{
    runtime_array_extent,
    runtime_array_of,
}
import AST::Node::Base::{
    Decl,
    Stmt,
}
import AST::Node::CanonicalNodes::canon_has_atomic
import AST::Node::Casting::dyn_cast_if_present
import AST::Node::Declarations::{
    FunctionDecl,
    StorageClass,
    VariableDecl,
}
import AST::Node::Expressions::ClosureExpr
import AST::Node::Statements::{
    DeclStmt,
    IndexedForStmt,
    LoopStmt,
    RangedForStmt,
    WhileLoopStmt,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Registry::DiagID
import Sema::Check::ConstEval::ConstEval
import Sema::Check::Move::Scans::BinderWriteScan
import Sema::SemaContext::SemaContext
import Support::NullAddr::is_null_addr

pub class ExtentFold derives RecursiveASTVisitor<ExtentFold> {
    pub var  sc:  *SemaContext
    priv var _ce: ConstEval
    /// The functions being walked, innermost last: the body a local's
    /// writes are looked for in.
    priv var _fns: [*FunctionDecl]
    /// The loops of the current body around the walk.
    priv var _loop: i32 = 0
    /// The header declaration of the innermost `for`: not in its body.
    priv var _for_init: *Stmt? = null
    priv var _remark:   bool   = false

    fn ExtentFold(self, sc: *SemaContext) {
        self.sc  = sc
        self._ce = ConstEval(sc)
    }

    fn run(self) {
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        self._remark = !self.sc->in_library()
        self.run(tu)
    }

    fn traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        self._fns.push(n)
        var outer = self._loop
        self._loop = 0
        var *r = RecursiveASTVisitor<ExtentFold>::traverse_function_decl(
            self,
            n,
        )

        self._loop = outer
        self._fns.pop()
        return r
    }

    fn traverse_closure_expr(self, n: *ClosureExpr) -> *ClosureExpr {
        var outer = self._loop
        self._loop = 0
        var *r = RecursiveASTVisitor<ExtentFold>::traverse_closure_expr(self, n)
        self._loop = outer
        return r
    }

    fn traverse_while_loop_stmt(self, n: *WhileLoopStmt) -> *WhileLoopStmt {
        ++self._loop
        var *r = RecursiveASTVisitor<ExtentFold>::traverse_while_loop_stmt(
            self,
            n,
        )

        --self._loop
        return r
    }

    fn traverse_loop_stmt(self, n: *LoopStmt) -> *LoopStmt {
        ++self._loop
        var *r = RecursiveASTVisitor<ExtentFold>::traverse_loop_stmt(self, n)
        --self._loop
        return r
    }

    fn traverse_ranged_for_stmt(self, n: *RangedForStmt) -> *RangedForStmt {
        ++self._loop
        var *r = RecursiveASTVisitor<ExtentFold>::traverse_ranged_for_stmt(
            self,
            n,
        )

        --self._loop
        return r
    }

    fn traverse_indexed_for_stmt(self, n: *IndexedForStmt) -> *IndexedForStmt {
        self._for_init = n->init
        ++self._loop
        var *r = RecursiveASTVisitor<ExtentFold>::traverse_indexed_for_stmt(
            self,
            n,
        )

        --self._loop
        return r
    }

    fn traverse_decl_stmt(self, n: *DeclStmt) -> *DeclStmt {
        var *r = RecursiveASTVisitor<ExtentFold>::traverse_decl_stmt(self, n)
        if self._remark && self._loop > 0 && self._for_init != unsafe (n as *Stmt) {
            self._per_iteration(n)
        }

        return r
    }

    /// OPT005R when `n` declares a runtime array the loop allocates again in
    /// each iteration: not a `static`, not a reference, not a folded length.
    priv fn _per_iteration(self, n: *DeclStmt) {
        var *v? = dyn_cast_if_present<VariableDecl>(n->decl)
        if v == &null {
            return
        }

        var *d = unwrap!(v)
        if d->is_poisoned()
            || d->rt_folded
            || d->is_thread
            || d->storage == StorageClass::Static
            || runtime_array_of(d->type_) == &null
            || peel_ref(d->type_) != d->type_ {
            return
        }

        var nm = self.sc->ctx->get_spelling(d->name.range)
        var b = self.sc->diag->report(
            DiagID::OPT005R,
            d->name.range.start,
            f"runtime array '{nm}' is allocated per iteration; it uses the heap when it does not fit",
        )

        b.first(d->name.range)
        b.emit()
    }

    fn visit_variable_decl(self, n: *VariableDecl) -> bool {
        var *ext? = runtime_array_extent(n)
        if ext == &null || n->is_poisoned() || self._fns.size() == 0 {
            return true
        }

        self._ce.frozen.clear()
        // each round freezes the local the last one stopped at; a handful
        // covers any extent a person writes
        for var round: u32 = 0; round < 8; ++round {
            var c = self._ce.eval_int(ext)
            if self._ce.reads_volatile {
                return true
            }

            if c.ok && !c.overflow && !c.neg {
                n->rt_folded = true
                n->rt_fold   = c.mag
                return true
            }

            var *v? = dyn_cast_if_present<VariableDecl>(self._ce.bad_decl)
            if v == &null || !self._never_written(unwrap!(v)) {
                return true
            }

            self._ce.frozen.push(unwrap!(v))
        }

        return true
    }

    /// `v` is a plain local `var` with an initializer, and nothing in the
    /// enclosing function writes it.
    priv fn _never_written(self, v: *VariableDecl) -> bool {
        if v->storage != StorageClass::Var
            || v->is_thread
            || v->init == &null
            || canon_has_atomic(v->type_)
            || is_global_storage(v) {
            return false
        }

        var *f = self._fns[self._fns.size() - 1]
        if f->body_block == &null {
            return false
        }

        return BinderWriteScan::only_reads(self.sc, unsafe (v as *Decl), unwrap!(f->body_block))
    }
}
