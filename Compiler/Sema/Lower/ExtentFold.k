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
///     `var` counts too when nothing in its function writes it after its
///     initializer (BinderWriteScan: an assignment, `++` / `--`, a mutable
///     `&`, a mutating method): ConstEval reads it as a constant
///     (ConstEval::frozen). A negative or overflowing value is not folded:
///     the run-time check stops the program as it would without the fold.
///
///     The fold decides storage only. The type stays the runtime array, so
///     what binds, converts and is checked is the same with or without it,
///     and a constant index past a folded extent is no compile-time error:
///     a fold never changes whether a program compiles.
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

import AST::DeclFacts::is_global_storage
import AST::ExprFacts::runtime_array_extent
import AST::Node::Base::Decl
import AST::Node::Casting::dyn_cast_if_present
import AST::Node::Declarations::{
    FunctionDecl,
    StorageClass,
    VariableDecl,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Sema::Check::ConstEval::ConstEval
import Sema::Check::Move::Scans::BinderWriteScan
import Sema::SemaContext::SemaContext

pub class ExtentFold derives RecursiveASTVisitor<ExtentFold> {
    pub var  sc:  *SemaContext
    priv var _ce: ConstEval
    /// The functions being walked, innermost last: the body a local's
    /// writes are looked for in.
    priv var _fns: [*FunctionDecl]

    fn ExtentFold(self, sc: *SemaContext) {
        self.sc  = sc
        self._ce = ConstEval(sc)
    }

    fn run(self) {
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        self.run(tu)
    }

    fn traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        self._fns.push(n)
        var *r = RecursiveASTVisitor<ExtentFold>::traverse_function_decl(
            self,
            n,
        )

        self._fns.pop()
        return r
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
            || is_global_storage(v) {
            return false
        }

        var *f = self._fns[self._fns.size() - 1]
        if f->body_block == &null {
            return false
        }

        var scan = BinderWriteScan()
        scan.binders.push(unsafe (v as *Decl))
        scan.dyn()->dispatch_stmt(unwrap!(f->body_block))
        return scan.sites.size() == 0
    }
}
