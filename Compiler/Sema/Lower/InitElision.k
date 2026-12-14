/// --- The Kairo Project --------------------- Sema/Lower/InitElision.k --- ///
///
/// Drop the default initialisation of an array every element of which is
/// written before any is read.
///
///   \detail
///     `var a: [T; n]` zero-fills its storage, and so does `var a: [T; N]`.
///     The common next statement overwrites every element:
///
///         var a: [u64; n]
///         for i in 0..a.size() {
///             a[i] = f(i)
///         }
///
///     LLVM does not remove a run-time sized fill ahead of such a loop, and
///     keeps the fixed one too, so Sema proves the fill dead and marks the
///     declaration (VariableDecl::init_elided); EmitIR then leaves the
///     storage unset. Every `-O` level, fixed and runtime extents alike.
///
///     The proof, every part required:
///       - `a` is a local `var` with no initializer whose element type is a
///         number or `bool`: trivial to build and to destroy, so skipping
///         the fill skips nothing but stores.
///       - the very next statement of the block is `for i in 0..hi`, with
///         `hi` the length: `a.size()`, or a constant equal to the extent
///         (a fixed one, or a folded one, ExtentFold).
///       - the loop body holds `a[i] = rhs` as a statement of its own, with
///         no other mention of `a` anywhere in the body (`rhs` included):
///         nothing reads, views, captures or takes the address of `a`
///         before the loop is done.
///       - the body has no `break`, `continue`, `label!` or `jump!` at any
///         depth, so no iteration skips the store and the loop ends only
///         when `i` reaches the length; and nothing in it writes `i`
///         (BinderWriteScan). A panic or a `return` leaves `a`'s scope, so
///         nothing reads `a` after one.
///
///   Phase: LOWER, after ExtentFold, before every other lowering: the loop
///   is still a `for` over a range.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::ExprFacts::runtime_array_of
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
}
import AST::Node::CanonicalNodes::canon_unqual
import AST::Node::Casting::dyn_cast_if_present
import AST::Node::Declarations::{
    StorageClass,
    VariableDecl,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    RangeExpr,
    SubscriptExpr,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::Node::Statements::{
    BreakStmt,
    CompoundStmt,
    ContinueStmt,
    DeclStmt,
    ExpressionStmt,
    IterKind,
    JumpIntrinsicStmt,
    LabelIntrinsicStmt,
    RangedForStmt,
}
import AST::Node::Types::FixedArrayType
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Sema::Check::ConstEval::ConstEval
import Sema::Check::Move::Scans::{
    BinderWriteScan,
    NameScan,
}
import Sema::SemaContext::SemaContext
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// Whether a loop body can leave an iteration or the loop other than by
/// finishing it or leaving the scope: `break`, `continue`, `label!`,
/// `jump!`.
pub class SkipScan derives RecursiveASTVisitor<SkipScan> {
    pub var found: bool = false

    fn SkipScan(self) { }

    fn visit_break_stmt(self, n: *BreakStmt) -> bool {
        self.found = true
        return false
    }

    fn visit_continue_stmt(self, n: *ContinueStmt) -> bool {
        self.found = true
        return false
    }

    fn visit_label_intrinsic_stmt(self, n: *LabelIntrinsicStmt) -> bool {
        self.found = true
        return false
    }

    fn visit_jump_intrinsic_stmt(self, n: *JumpIntrinsicStmt) -> bool {
        self.found = true
        return false
    }
}

pub class InitElision derives RecursiveASTVisitor<InitElision> {
    pub var  sc:  *SemaContext
    priv var _ce: ConstEval
    priv var _tu: TypeUtil

    fn InitElision(self, sc: *SemaContext) {
        self.sc  = sc
        self._ce = ConstEval(sc)
        self._tu = TypeUtil(sc)
    }

    fn run(self) {
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        self.run(tu)
    }

    fn visit_compound_stmt(self, n: *CompoundStmt) -> bool {
        for var i: usize = 0; i + 1 < n->body.size(); ++i {
            if is_null_addr(n->body[i]) || is_null_addr(n->body[i + 1]) {
                continue
            }

            var *ds? = dyn_cast_if_present<DeclStmt>(n->body[i])
            var *lp? = dyn_cast_if_present<RangedForStmt>(n->body[i + 1])
            if ds == &null || lp == &null {
                continue
            }

            var *v? = dyn_cast_if_present<VariableDecl>(ds->decl)
            if v != &null && self._fills(unwrap!(v), unwrap!(lp)) {
                v->init_elided = true
            }
        }

        return true
    }

    /// The extent of `v`'s array when the declaration is one the elision
    /// may apply to, the bound check aside: `*fixed` says whether the
    /// extent is a constant, in `*len`.
    priv fn _candidate(self, v: *VariableDecl, len: *u64, fixed: *bool) -> bool {
        if v->is_poisoned()
            || v->init != &null
            || v->storage != StorageClass::Var
            || v->is_thread
            || v->type_ == &null
            || unwrap!(v->type_)->canonical == &null {
            return false
        }

        var *a? = dyn_cast_if_present<FixedArrayType>(
            canon_unqual(unwrap!(v->type_)->canonical),
        )

        if a == &null {
            return false
        }

        var *el = unwrap!(a)->element
        if !self._tu.is_integer(el) && !self._tu.is_float(el) && !self._tu.is_bool(el) {
            return false
        }

        if unwrap!(a)->has_number() {
            *len   = unwrap!(a)->size_bits as u64
            *fixed = true
            return true
        }

        if runtime_array_of(v->type_) == &null {
            return false
        }

        *len   = v->rt_fold
        *fixed = v->rt_folded
        return true
    }

    /// `lp` writes every element of `v` before anything reads `v`.
    priv fn _fills(self, v: *VariableDecl, lp: *RangedForStmt) -> bool {
        var len:  u64 = 0
        var fixed     = false
        if !self._candidate(v, &len, &fixed) {
            return false
        }

        if lp->is_eval
            || lp->iter_kind != IterKind::RangeLit
            || lp->bindings.size() != 1
            || is_null_addr(lp->body) {
            return false
        }

        var *i? = lp->bindings.get(0)->decl
        var *r? = dyn_cast_if_present<RangeExpr>(
            self._tu.strip_parens(lp->iterable),
        )

        if i == &null || r == &null || r->begin == &null || r->end == &null || r->is_inclusive {
            return false
        }

        var lo = self._ce.eval_int(r->begin)
        if !lo.ok || lo.overflow || lo.neg || lo.mag != 0 {
            return false
        }

        var vd: *Decl = v
        if self._ce.runtime_size_of(r->end) != vd {
            var hi = self._ce.eval_int(r->end)
            if !fixed || !hi.ok || hi.overflow || hi.neg || hi.mag != len {
                return false
            }
        }

        var skip = SkipScan()
        skip.dyn()->dispatch_stmt(lp->body)
        if skip.found {
            return false
        }

        var writes = BinderWriteScan()
        writes.binders.push(unsafe (unwrap!(i) as *Decl))
        writes.dyn()->dispatch_stmt(lp->body)
        if writes.sites.size() != 0 {
            return false
        }

        var stores: usize = 0
        for var k: usize = 0; k < lp->body->body.size(); ++k {
            var *s? = lp->body->body[k]
            if is_null_addr(s) {
                continue
            }

            var *rhs? = self._store_rhs(unwrap!(s), vd, unwrap!(i))
            if rhs != &null {
                stores += 1
                if self._names(unwrap!(rhs), vd) {
                    return false
                }

                continue
            }

            var scan = NameScan()
            scan.d = vd
            scan.dyn()->dispatch_stmt(unwrap!(s))
            if scan.found {
                return false
            }
        }

        return stores == 1
    }

    /// `s` is `a[i] = rhs` on the builtin subscript: `rhs`, else null.
    priv fn _store_rhs(self, s: *Stmt, a: *Decl, i: *Decl) -> *Expr? {
        var *es? = dyn_cast_if_present<ExpressionStmt>(s)
        if es == &null {
            return &null
        }

        var *asn? = dyn_cast_if_present<AssignOperatorExpr>(
            self._tu.strip_parens(es->expr),
        )

        if asn == &null || asn->op_token.kind != TokenKind::OpEqual || asn->resolved_op != &null {
            return &null
        }

        var *sub? = dyn_cast_if_present<SubscriptExpr>(
            self._tu.strip_parens(asn->lhs),
        )

        if sub == &null || sub->resolved_op != &null {
            return &null
        }

        if !self._is_name(sub->base, a) || !self._is_name(sub->index, i) {
            return &null
        }

        return asn->rhs
    }

    priv fn _is_name(self, e: *Expr?, d: *Decl) -> bool {
        var *x? = dyn_cast_if_present<NamedIdentExpr>(self._tu.strip_parens(e))
        return x != &null && x->resolved_decl == d
    }

    priv fn _names(self, e: *Expr, d: *Decl) -> bool {
        var scan = NameScan()
        scan.d = d
        scan.dyn()->dispatch_expr(e)
        return scan.found
    }
}
