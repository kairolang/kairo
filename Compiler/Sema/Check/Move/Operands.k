/// --- The Kairo Project ------------------- Sema/Check/Move/Operands.k --- ///
///
///   MoveCheck, part: derived operands. The left operand of an `a + b` derived
///   from `op +=` is copied into the result unless nothing reads it again, and
///   the left operand of `x ?? y` likewise; whether it moves is decided once
///   every body is walked (_settle_derived): read again on some path, or with
///   its address taken, it is a copy its type cannot make (SC182E).
///
///   \par Boundary
///     Called by Exprs.k; settled by run. Writes `_derived_sites` and `_st`;
///     SemaContext::move_sites.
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

import AST::DeclFacts::place_has_const_root
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::canon_unqual
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    FieldDecl,
    FunctionDecl,
}
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::OperatorFacts::OperatorFacts
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::NoteText::type_declared_here
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::ClassLifecycle::{
    LifecycleCategory,
    LifecycleFacts,
    LifecycleTri,
    lifecycle_of,
    moves_on_pass,
}
import Sema::Check::Conformance::ConformanceChecking
import Sema::Check::Move::Copies
import Sema::Check::Move::Marks
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Pending
import Sema::Check::Move::Places
import Sema::Check::Move::Report
import Sema::Check::Move::Scans::NameScan
import Sema::Check::Move::State::{
    MoveKind,
    PendingMove,
}
import Sema::Lower::LowerSynth::LowerSynth
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

extend MoveCheck {
    /// Each derived `a + b`, and each `x ?? y`, whose left operand waited on
    /// a later read (_derived_operand, _coalesce_operand): never read
    /// again, it moves into the result;
    /// read again on some path, or with its address taken, it is a copy
    /// its type cannot make (SC182E).
    prot fn _settle_derived(self) {
        for var i: usize = 0; i < self._derived_sites.size(); ++i {
            var *bo = self._derived_sites[i]
            var key = (bo->lhs as usize as u64)
            var *x? = self._tu.strip_parens(bo->lhs)
            var *d? = cast<NamedIdentExpr>(unwrap!(x))->resolved_decl
            if self._demoted.count(key) == 0 && self._addr.count((if (d != null) => (unwrap!(d) as usize) else => (0 as usize)) as u64) == 0 {
                self.sc->move_sites.insert(key)
                self.n_moves += 1
                continue
            }

            var read: *Expr? = null
            var it           = self._derived_read.find(key)
            if it != self._derived_read.end() {
                read = unsafe (it->second as usize as unsafe *Expr as *Expr)
            }

            var nm = self._spelled(unwrap!(x))
            var why = if (read != &null) => (f"'{nm}' is read again later, so it cannot be moved into the result")
                      else => f"The address of '{nm}' is taken in this function, so it cannot be moved into the result"
            if bo->op_token.kind == TokenKind::OpQuestionQuestion {
                self._coalesce_copy_error(bo, why, read)
            } else {
                self._derived_copy_error(bo, why, read)
            }
        }
    }

    /// `a + b` through an `op +` derived from `op +=` copies `a`, applies
    /// `+=` to the copy and yields it (operator-overloading.mdx, Compound
    /// assignment; OperatorLowering::_derived_sum). A temporary `a` is
    /// built in the copy's place. An lvalue `a` whose type cannot be copied
    /// moves into the result instead when it is a local or a by-value
    /// parameter that nothing reads again on any path, the next iteration
    /// of a loop included (a PendingMove, settled by _settle_derived). A
    /// right operand that names `a` reads it after the move, so `a + a` is
    /// a copy. Any other place (a field, `*p`, an element, a const binding,
    /// a global, a local captured by a closure) is refused here, with the
    /// `.copy()` fix-it.
    prot fn _derived_operand(self, bo: *Expressions::BinaryOperatorExpr) {
        var *f? = dyn_cast_if_present<FunctionDecl>(bo->resolved_op)
        if f == &null || is_null_addr(bo->lhs) || bo->lhs->is_poisoned() {
            return
        }

        var ck = OperatorFacts::compound_of(bo->op_token.kind)
        if ck == TokenKind::TkUnknown || OperatorFacts::op_kind(f) != ck {
            return
        }

        var *x? = self._tu.strip_parens(bo->lhs)
        if x == &null || x->value_category != Expr::ValueCategory::LValue {
            return
        }

        var sym         = self.sc->ctx->get_spelling(bo->op_token)
        var csym        = sym.copy() + "="
        var tf          = LifecycleFacts()
        var rd:  *Decl? = null
        if self._uncopyable_facts(bo->lhs->type_, &tf, &rd) == &null {
            self._deprecated_copy(
                bo->lhs->range,
                bo->lhs->type_,
                f"'{sym}' is derived from 'op {csym}', which copies its left operand '{self._spelled(x)}'",
                &null,
            )

            return
        }

        var *d? = if (isa<NamedIdentExpr>(x)) => (cast<NamedIdentExpr>(x)->resolved_decl)
                  else => &null
        var local = self._returned_local(x)
            && !self._const_place(x)
            && !place_has_const_root(x)
            && !self._names(bo->rhs, d)
        if !local {
            var nm = self._spelled(x)
            var why = f"'{nm}' is not a local variable or by-value parameter read for the last time here, so it cannot be moved into the result"
            if d != &null && self._names(bo->rhs, d) {
                why = f"The right operand reads '{nm}' too, so it cannot be moved into the result"
            }

            self._derived_copy_error(bo, why, &null)
            return
        }

        var pm = PendingMove()
        pm.d          = unwrap!(d)
        pm.path       = ""
        pm.site       = bo->lhs
        pm.is_derived = true
        self._st.add_pending(pm)
        for var i: usize = 0; i < self._derived_sites.size(); ++i {
            if self._derived_sites[i] == bo {
                return
            }
        }

        self._derived_sites.push(bo)
    }

    /// `x ?? y` whose result is only read in place (_in_place: the
    /// receiver of a `const self` method, an argument to a `const`
    /// parameter, the base of a field read, a `string` hole of an
    /// f-string) borrows its operands instead of
    /// taking a value out of either, when its payload cannot be copied: the
    /// value is the operand it picks, where it is, so neither moves and
    /// neither is copied (CoalesceLowering reads the coalesce_borrows mark).
    /// Only a left operand the lowering reads again in place (a name or a
    /// field path, LowerSynth::rereadable_place; or a `?.` chain of fields
    /// off a name, LowerSynth::safe_field_path, whose last field is the
    /// payload or a `T?` of it) and a result of that payload's own type. Every other
    /// `??` takes the value (_coalesce_operand, _coalesce_fallback).
    prot fn _coalesce_borrows(self, bo: *Expressions::BinaryOperatorExpr) -> bool {
        if self._in_place != bo
            || bo->is_poisoned()
            || bo->type_ == &null
            || is_null_addr(bo->lhs)
            || is_null_addr(bo->rhs)
            || bo->lhs->type_ == &null
            || bo->rhs->type_ == &null {
            return false
        }

        var *x?  = self._tu.strip_parens(bo->lhs)
        var safe = LowerSynth::safe_field_path(x)
        if x == &null
            || (!safe
                && (x->value_category != Expr::ValueCategory::LValue
                    || !LowerSynth::rereadable_place(x))) {
            return false
        }

        var *inner? = self._tu.nullable_inner(self._tu.as_value(bo->lhs->type_))
        if inner == &null || inner->is_dependent() || inner->is_instantiation_dependent() {
            return false
        }

        // `x ?? y` with `y: T?` is a `T?` built from the payload: a copy.
        var *pay? = canon_unqual(inner)
        if canon_unqual(self._tu.as_value(bo->type_)) != pay
            || canon_unqual(self._tu.as_value(bo->rhs->type_)) != pay {
            return false
        }

        // The last field is the payload, or a `T?` of it the lowering tests
        // like one more `?.` step.
        if safe {
            var *ch = cast<ChainExpr>(x)
            var *f? = self._tu.as_value(
                ch->steps.get(ch->steps.size() - 1)->resolved_type,
            )

            var *fi? = self._tu.nullable_inner(f)
            if fi != &null {
                f = fi
            }

            if canon_unqual(f) != pay {
                return false
            }
        }

        var tf         = LifecycleFacts()
        var rd: *Decl? = null
        if self._uncopyable_facts(inner, &tf, &rd) == &null {
            return false
        }

        self.sc->coalesce_borrows.insert(bo as usize as u64)
        return true
    }

    /// The base `(e).f.g` reads in place: every step a field read with `.`,
    /// and the part read either itself read in place (_in_place) or of a
    /// type that copies, so only the part is copied out. Null otherwise.
    prot fn _field_read_base(self, ch: *ChainExpr) -> *Expr? {
        var n = ch->steps.size()
        if n == 0
            || ch->base == &null
            || ch->type_ == &null
            || !LowerSynth::field_steps(ch, n, false) {
            return &null
        }

        if self._in_place != ch {
            var tf         = LifecycleFacts()
            var rd: *Decl? = null
            if self._uncopyable_facts(ch->type_, &tf, &rd) != &null {
                return &null
            }
        }

        return self._tu.strip_parens(ch->base)
    }

    /// `x ?? y` takes the value out of `x` when it is not null
    /// (Compiler/Spec/Nullables.md#coalesce: `if x? => x else y`). A payload
    /// the type can copy is copied, so `x` is only read. A payload that
    /// cannot be copied moves out instead, by the rule of the derived `a + b`
    /// (_derived_operand): a local or by-value parameter that nothing reads
    /// again on any path, the next iteration of a loop included, moves into
    /// the result (a PendingMove settled by _settle_derived), and
    /// CopyMoveLowering's `x as T?&&` is the operand CoalesceLowering binds
    /// and moves from. Any other place, or one read again, is SC182E.
    prot fn _coalesce_operand(self, bo: *Expressions::BinaryOperatorExpr) {
        if is_null_addr(bo->lhs) || bo->lhs->is_poisoned() || bo->lhs->type_ == &null {
            return
        }

        var *x? = self._tu.strip_parens(bo->lhs)
        if x == &null || x->value_category != Expr::ValueCategory::LValue {
            return
        }

        var *inner? = self._tu.nullable_inner(self._tu.as_value(bo->lhs->type_))
        var moves   = self._payload_moves(inner)
        if moves == LifecycleTri::No {
            return
        }

        var *d? = if (isa<NamedIdentExpr>(x)) => (cast<NamedIdentExpr>(x)->resolved_decl)
                  else => &null
        if moves == LifecycleTri::Unknown {
            self._take_by_instance(bo, bo->lhs, x, self._names(bo->rhs, d))
            return
        }

        var nm = self._spelled(x)
        if d != &null && self._names(bo->rhs, d) {
            self._coalesce_copy_error(
                bo,
                f"The right operand reads '{nm}' too, so it cannot be moved into the result",
                &null,
            )

            return
        }

        if self._const_place(x) || place_has_const_root(x) {
            self._coalesce_copy_error(
                bo,
                f"'{nm}' is const, so it cannot be moved into the result",
                &null,
            )

            return
        }

        if !self._returned_local(x) {
            self._coalesce_copy_error(
                bo,
                f"'{nm}' is not a local variable or by-value parameter read for the last time here, so it cannot be moved into the result",
                &null,
            )

            return
        }

        var pm = PendingMove()
        pm.d          = unwrap!(d)
        pm.path       = ""
        pm.site       = bo->lhs
        pm.is_derived = true
        self._st.add_pending(pm)
        for var i: usize = 0; i < self._derived_sites.size(); ++i {
            if self._derived_sites[i] == bo {
                return
            }
        }

        self._derived_sites.push(bo)
    }

    /// Whether a `??` that takes a value of type `t` out of a place has to
    /// move it: No when `t` copies, Unknown when a generic parameter decides.
    priv fn _payload_moves(self, t: *Type?) -> LifecycleTri {
        if t == &null {
            return LifecycleTri::No
        }

        if !t->is_dependent() {
            var tf         = LifecycleFacts()
            var rd: *Decl? = null
            return if (self._uncopyable_facts(t, &tf, &rd) != &null) => (LifecycleTri::Yes)
                   else => LifecycleTri::No
        }

        if moves_on_pass(self.sc, t) {
            return LifecycleTri::Yes
        }

        return if (lifecycle_of(self.sc)->facts_of_type(
                   t,
               ).category == LifecycleCategory::Unknown) => (LifecycleTri::Unknown)
               else => LifecycleTri::No
    }

    /// Operand `e` of `bo` (`x` without its parentheses), whose value the
    /// `??` takes and whose category the instance decides. A local or
    /// by-value parameter moves at its last use, as any transfer of such a
    /// value does (_dependent_transfer). Any other place, or one the other
    /// operand names (`named`), copies at every instance, and one that
    /// cannot copy the value reports it (ConformanceChecking::_reuse_in).
    priv fn _take_by_instance(self,
                              bo:    *Expressions::BinaryOperatorExpr,
                              e:     *Expr,
                              x:     *Expr,
                              named: bool) {
        if self._returned_local(x) && !named && !self._const_place(x) && !place_has_const_root(x) {
            self._dependent_transfer(e)
            return
        }

        if !self._st.dead {
            self._keep_reuse(e, bo)
        }
    }

    /// `x?.m` is `if x? => x.m else null` (Compiler/Spec/Nullables.md#safe-access),
    /// so its value is the field `x.m` taken out as an `if` arm takes a field
    /// (_if_arm): a field is no local or by-value parameter, so it cannot move
    /// into the value, and a payload that cannot be copied is SC182E here
    /// instead of a copy the backend refuses. A chain that ends in a method
    /// yields that call's result and reads the field only as its receiver.
    /// The left operand of a `??` that borrows (_borrowed_lhs) takes no
    /// value: the field is read where it is.
    prot fn _safe_access_copy(self, ch: *ChainExpr) {
        var n = ch->steps.size()
        if self._uneval > 0
            || self._borrowed_lhs == ch
            || ch->is_poisoned()
            || ch->type_ == &null
            || n == 0 {
            return
        }

        var safe = false
        for var i: usize = 0; i < n; ++i {
            var k = ch->steps.get(i)->access_kind
            if k == ChainExpr::AccessKind::QuestionDot
                || k == ChainExpr::AccessKind::QuestionArrow {
                safe = true
                break
            }
        }

        if !safe || dyn_cast_if_present<FieldDecl>(ch->steps.get(n - 1)->resolved_decl) == &null {
            return
        }

        var *pay? = self._tu.strip_nullables(self._tu.as_value(ch->type_))
        if pay == &null || pay->is_dependent() || pay->is_instantiation_dependent() {
            return
        }

        var tf         = LifecycleFacts()
        var rd: *Decl? = null
        if self._uncopyable_facts(pay, &tf, &rd) == &null {
            return
        }

        var nm = self._spelled(ch)
        var ts = self._tu.str(pay)
        var b = self.sc->diag->report(
            DiagID::SC182E,
            ch->range.start,
            f"cannot copy a value of type '{ts}': '{nm}' copies the field out when the value is not null, and that value cannot be copied",
        )

        b.first(ch->range)
        b.note(
            ch->range.start,
            "'?.' reads as an 'if' expression whose arm is the field, and a field cannot be moved into its value",
        )

        if ConformanceChecking(self.sc).copy_method(pay) != &null {
            self._copy_fix(
                &b,
                ch,
                f"'{ts}' has a 'copy' method: write '{self._copy_text(ch)}' to copy the value",
                "copy it explicitly",
            )
        }

        self._payload_copy_notes(&b, ch, pay, &null)
        b.emit()
        ch->poison()
        self.n_errored += 1
    }

    /// SC182E at the left operand of `x ?? y`, whose payload cannot be
    /// copied and cannot move out: `why` says why it cannot move, `read`
    /// (or null) is the read that follows it. The fix-it takes a copy
    /// with `x?.copy()` where the payload copies itself.
    priv fn _coalesce_copy_error(self,
                                 bo:        *Expressions::BinaryOperatorExpr,
                                 const why: string,
                                 read:      *Expr?) {
        var *x?     = self._tu.strip_parens(bo->lhs)
        var *inner? = self._tu.nullable_inner(self._tu.as_value(bo->lhs->type_))

        var nm = self._spelled(unwrap!(x))
        var b = self.sc->diag->report(
            DiagID::SC182E,
            bo->lhs->range.start,
            f"cannot copy a value of type '{self._tu.str(inner)}': '??' takes the value out of '{nm}' when it is not null, and that value cannot be copied",
        )

        b.first(bo->lhs->range)
        b.note(bo->lhs->range.start, why)
        self._payload_copy_fix(&b, bo->lhs, inner)
        self._payload_copy_notes(&b, bo->lhs, inner, read)
        b.emit()
        bo->poison()
        self.n_errored += 1
    }

    /// The right operand of `x ?? y` is the value when `x` is null, as the
    /// else arm of an `if` expression is (_if_arm): a local or by-value
    /// parameter whose value (a `T?`'s payload, for a nullable `y`) cannot
    /// be copied moves into the result, and is moved-from after the `??`
    /// on the path that ran it. Any other such place is SC182E.
    prot fn _coalesce_fallback(self, bo: *Expressions::BinaryOperatorExpr) {
        var *y = bo->rhs
        if is_null_addr(y) || y->is_poisoned() || y->type_ == &null || bo->is_poisoned() {
            return
        }

        var *x? = self._tu.strip_parens(y)
        if x == &null || x->value_category != Expr::ValueCategory::LValue {
            return
        }

        var *t?     = self._tu.as_value(y->type_)
        var *inner? = self._tu.nullable_inner(t)
        var *pay?   = if (inner != &null) => (inner) else => t
        var moves   = self._payload_moves(pay)
        if moves == LifecycleTri::No {
            return
        }

        if moves == LifecycleTri::Unknown {
            self._take_by_instance(bo, y, x, false)
            return
        }

        var nm    = self._spelled(x)
        var konst = self._const_place(x) || place_has_const_root(x)
        if !konst && self._returned_local(x) {
            self.sc->move_sites.insert(y as usize as u64)
            self.n_moves += 1
            self._mark(
                y,
                "into the value of '??'",
                MoveKind::Transfer,
                y->type_,
            )

            return
        }

        var why = if (konst) => (f"'{nm}' is const, so it cannot be moved into the result")
                  else => f"'{nm}' is not a local variable or by-value parameter, so it cannot be moved into the result"
        var b = self.sc->diag->report(
            DiagID::SC182E,
            y->range.start,
            f"cannot copy a value of type '{self._tu.str(pay)}': '??' yields its right operand '{nm}' when the left one is null, and that value cannot be copied",
        )

        b.first(y->range)
        b.note(y->range.start, why)
        if inner != &null {
            self._payload_copy_fix(&b, y, inner)
        } else {
            self._offer_copy(&b, y)
        }

        self._payload_copy_notes(&b, y, pay, &null)
        b.emit()
        bo->poison()
        self.n_errored += 1
    }

    /// On `b`, the fix-it that copies the payload `inner` of the nullable
    /// place `e` (`e?.copy()`, a `T?` again) when `inner` copies itself.
    prot fn _payload_copy_fix(self, b: *DiagBuilder, e: *Expr, inner: *Type?) {
        if ConformanceChecking(self.sc).copy_method(inner) == &null {
            return
        }

        var shown = self._spelled(unwrap!(self._tu.strip_parens(e)))
        var text = if (self._copy_bare(e)) => (shown + "?.copy()") else => "(" + shown + ")?.copy()"
        b->note(
            e->range.end,
            f"'{self._tu.str(inner)}' has a 'copy' method: write '{text}' to copy the value",
        )

        if !self._copy_bare(e) {
            b->child_fix(
                SourceRange(e->range.start, e->range.start),
                "(",
                "copy it explicitly",
            )

            b->child_fix(
                SourceRange(e->range.end, e->range.end),
                ")?.copy()",
                "copy it explicitly",
            )

            return
        }

        b->child_fix(
            SourceRange(e->range.end, e->range.end),
            "?.copy()",
            "copy it explicitly",
        )
    }

    /// On `b`, reported at `at`: why `t` cannot be copied, the read that
    /// follows the copy (`read`, or null) and where `t` is declared.
    priv fn _payload_copy_notes(self, b: *DiagBuilder, at: *Expr, t: *Type?, read: *Expr?) {
        var tf             = LifecycleFacts()
        var rd:     *Decl? = null
        var *facts?        = self._uncopyable_facts(t, &tf, &rd)
        if facts != &null && facts->why_not_copyable.size() > 0 {
            b->note(
                at->range.start,
                f"'{self._tu.str(t)}' cannot be copied: {facts->why_not_copyable}",
            )
        }

        if read != &null {
            b->note(read->range.start, "read again here")->child_first(
                read->range,
            )
        }

        if rd != &null {
            b->note(rd->range.start, type_declared_here())->child_first(
                unwrap!(rd)->range,
            )
        }
    }

    /// SC182E at the left operand of the derived `bo`, which copies it:
    /// `why` says why it cannot move instead, `read` (or null) is the read
    /// that follows it.
    priv fn _derived_copy_error(self,
                                bo:        *Expressions::BinaryOperatorExpr,
                                const why: string,
                                read:      *Expr?) {
        var *x?  = self._tu.strip_parens(bo->lhs)
        var nm   = self._spelled(unwrap!(x))
        var sym  = self.sc->ctx->get_spelling(bo->op_token)
        var csym = sym.copy() + "="
        if self._no_copy(
            bo->lhs,
            f"'{sym}' is derived from 'op {csym}': it copies its left operand '{nm}', applies '{csym}' to the copy and yields it; write '{nm} {csym} ...' to change it in place. {why}",
            true,
            &null,
            read,
        ) {
            bo->poison()
        }
    }

    /// `e` names the binding `d` anywhere.
    priv fn _names(self, e: *Expr?, d: *Decl?) -> bool {
        if e == &null || d == &null {
            return false
        }

        var scan = NameScan()
        scan.d = d
        scan.dyn()->dispatch_expr(e)
        return scan.found
    }
}
