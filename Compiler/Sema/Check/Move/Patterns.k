/// --- The Kairo Project ------------------- Sema/Check/Move/Patterns.k --- ///
///
///   MoveCheck, part: patterns and match binders. A `case var x` binder of a
///   type that cannot be copied borrows what it matched (PatternTyping). A
///   transfer of one inside a constructor pattern (`case .Found(var x)`), as
///   the arm's value, a return, a by-value argument or an initializer, takes
///   the payload by move when the match owns its scrutinee: a temporary, or a
///   local or by-value parameter of the body (_owned_scrutinee). That scrutinee
///   is then moved-from, from the transfer on, so a later read of it is a use
///   after move. Over any other scrutinee the transfer is a copy the type
///   cannot make (Copies.k). The binder stays read-only either way; once every
///   body is walked it names the payload by `T&` (VariableDecl::moves_payload,
///   _settle_taken), and each of its transfers moves the payload out at that
///   point.
///
///   \par Boundary
///     Called by the class's pattern hooks, Exprs.k and Stmts.k (match),
///     Transfers.k (_take_payload); settled by run. Writes `_pattern_scrut`,
///     `_ctor_depth`, `_binder_scrut`, `_match_binders`, `_taken`,
///     `_pattern_on`, `_unbuilt_tuple`.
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

import AST::ASTSupport::FrozenList
import AST::Node::Base::{
    AstPattern,
    Decl,
    Expr,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    StorageClass,
    StructDecl,
    VariableDecl,
}
import AST::Node::Expressions
import AST::Node::Patterns::{
    BindingPattern,
    ConstructorPattern,
    TupleDestructurePattern,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::Node::Statements
import Diagnostic::NoteText::type_declared_here
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::ClassLifecycle::{
    LifecycleFacts,
    moves_on_pass,
}
import Sema::Check::Move::Conds
import Sema::Check::Move::Copies
import Sema::Check::Move::Flow
import Sema::Check::Move::Marks
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Places
import Sema::Check::Move::State::{
    MoveKind,
    MoveState,
    PlacedBinder,
    move_join,
}
import Sema::Check::Move::Transfers
import Sema::Check::PatternSpace::PatternSpace
import Sema::Type::BinderBorrow::binder_copies
import Support::NullAddr::is_null_addr

extend MoveCheck {
    /// `var (x, y) = t`: each binder takes its part of the value. A value
    /// whose type moves is moved as a whole into the destructuring, as
    /// `var w = t` moves it (TupleLowering then binds it by value and moves
    /// each part into its binder), and a later read of `t` is SC052E. A
    /// `*x` binder points into the value where it is, so with one the
    /// value is read in place and a plain binder of a part that cannot be
    /// copied is refused.
    prot fn _walk_destructuring(self,
                                n: *Statements::DestructuringDeclStmt) -> *Statements::DestructuringDeclStmt {
        var out = self._base_traverse_destructuring_decl_stmt(n)

        if is_null_addr(n->value)
            || n->value->is_poisoned()
            || !moves_on_pass(self.sc, n->value->type_) {
            return out
        }

        var in_place = false
        for var i: usize = 0; i < n->bindings.size(); ++i {
            var *b = n->bindings.get(i)
            if !is_null_addr(b) && b->shorthand.has(Statements::BindingShorthand::Pointer) {
                in_place = true
            }
        }

        if !in_place {
            self._transfer(n->value, "into the destructured binders")
            return out
        }

        for var i: usize = 0; i < n->bindings.size(); ++i {
            var *b = n->bindings.get(i)
            if is_null_addr(b)
                || b->is_discard
                || b->shorthand.has(Statements::BindingShorthand::Pointer)
                || b->decl == &null
                || unwrap!(b->decl)->type_ == &null
                || unwrap!(b->decl)->is_poisoned() {
                continue
            }

            var *t? = if (unwrap!(unwrap!(b->decl)->type_)->canonical != &null) => (unwrap!(unwrap!(b->decl)->type_)->canonical)
                            else => unwrap!(b->decl)->type_
            var tf             = LifecycleFacts()
            var rd:     *Decl? = null
            var *facts?        = self._uncopyable_facts(t, &tf, &rd)

            if facts == &null {
                continue
            }

            var nm = self.sc->ctx->get_spelling(unwrap!(b->decl)->name)
            var kb = self.sc->diag->report(
                DiagID::SC182E,
                b->range.start,
                f"cannot copy a value of type '{self._tu.str(self._tu.as_value(t))}': {facts->why_not_copyable}",
            )

            kb.first(b->range)
            kb.note(
                b->range.start,
                f"a '*' binder reads the value in place, so '{nm}' is a copy of its part; bind '*{nm}' for its address instead",
            )

            if rd != &null {
                kb.note(rd->range.start, type_declared_here())->child_first(
                    unwrap!(rd)->range,
                )
            }

            kb.emit()
            unwrap!(b->decl)->poison()
            self.n_errored += 1
        }

        return out
    }

    /// A binder inside it binds part of a payload (_binder_scrut).
    prot fn _walk_constructor_pattern(self, n: *ConstructorPattern) -> *ConstructorPattern {
        var saved  = self._part_in.copy()
        var fields = self._part_fields
        self._part_in = self._part_of(n)
        self._part_fields = fields
            && (isa_and_present<StructDecl>(n->resolved_decl)
                || isa_and_present<ClassDecl>(n->resolved_decl))
        self._ctor_depth += 1
        var out = self._base_traverse_constructor_pattern(n)

        self._ctor_depth -= 1
        self._part_in     = saved.copy()
        self._part_fields = fields
        return out
    }

    /// A tuple pattern over a tuple literal, which is never built, matches
    /// element by element (_note_placed).
    prot fn _walk_tuple_pattern(self, n: *TupleDestructurePattern) -> *TupleDestructurePattern {
        var *saved? = self._pattern_on
        var *t? = dyn_cast_if_present<Expressions::TupleLiteralExpr>(
            self._tu.strip_parens(saved),
        )

        var each = t != &null && t->elements.size() == n->elements.size()
        for var i: usize = 0; i < n->elements.size() && !self.stop; ++i {
            if each {
                self._pattern_on = unwrap!(t)->elements[i]
            }

            self._dispatch_pattern(*n->elements.get(i))
        }

        self._pattern_on = saved
        return n
    }

    /// The part of the scrutinee the pattern `p` is matched against.
    priv fn _part_of(self, p: *AstPattern) -> string {
        if self._ctor_depth == 0 || !self._part_fields || p->field_decl == &null {
            return self._part_in.copy()
        }

        var nm = self._tu.decl_name(unwrap!(p->field_decl))
        return if (self._part_in.size() == 0) => (nm) else => f"{self._part_in}.{nm}"
    }

    /// The binder `vd` of `n` names what it matched where it is, unless it is
    /// a copy (BinderBorrow::binder_in_place, but for a scalar whose address
    /// is taken: a move leaves what it held).
    priv fn _note_placed(self, n: *BindingPattern, vd: *VariableDecl) {
        if vd->storage == StorageClass::Const && binder_copies(&self._tu, vd->type_)
            || vd->storage != StorageClass::Const
                && !(vd->borrows || vd->borrow_inst || vd->moves_payload) {
            return
        }

        var key = vd as usize as u64
        if self._placed_at.find(key) != self._placed_at.end() {
            return
        }

        self._placed_at[key] = self._placed.size() as u64
        self._placed.push(
            PlacedBinder { scrut: self._pattern_on, path: self._part_of(n) },
        )
    }

    /// `case var v`: the binder is a copy of what it matched (MatchLowering
    /// reads the scrutinee in place, by `const T&`), so a type that cannot
    /// be copied is refused here, not in clang; `case const v` reads it
    /// without a copy.
    prot fn _walk_binding_pattern(self, n: *BindingPattern) -> *BindingPattern {
        var out = self._base_traverse_binding_pattern(n)

        var *vd? = dyn_cast_if_present<VariableDecl>(n->decl)
        if vd != &null && vd->borrow_inst {
            self._inst_binders.push(vd)
        }

        // Each entry into the arm binds it anew: a move out of it on an
        // earlier pass of a loop says nothing about this one.
        if vd != &null && self._pattern_scrut != &null {
            self._match_binders.insert(vd as usize as u64)
            self._st.clear(vd, "")
            self._note_placed(n, vd)
        }

        if vd != &null && self._pattern_scrut != &null && self._ctor_depth > 0 {
            self._binder_scrut[vd as usize as u64] = (self._pattern_scrut as usize as u64)
        }

        // A walk over a tree this pass has already decided starts from the
        // borrow PatternTyping made; the move is decided again (run).
        if vd != &null && vd->moves_payload {
            vd->moves_payload = false
            vd->borrows       = true
        }

        // A binder that borrows copies nothing (PatternTyping::_type_binder).
        if n->is_const
            || vd == &null
            || vd->borrows
            || vd->borrow_inst
            || vd->type_ == &null
            || vd->is_poisoned() {
            return out
        }

        var *t? = if (unwrap!(vd->type_)->canonical != &null) => (unwrap!(vd->type_)->canonical)
                        else => vd->type_
        var tf             = LifecycleFacts()
        var rd:     *Decl? = null
        var *facts?        = self._uncopyable_facts(t, &tf, &rd)
        if facts == &null {
            return out
        }

        var nm = self.sc->ctx->get_spelling(vd->name)
        var kb = self.sc->diag->report(
            DiagID::SC182E,
            n->range.start,
            f"cannot copy a value of type '{self._tu.str(self._tu.as_value(t))}': {facts->why_not_copyable}",
        )

        kb.first(n->range)
        kb.note(
            n->range.start,
            f"the binder 'var {nm}' is a copy of what it matched; 'const {nm}' reads it in place",
        )

        var kw = SourceRange()
        kw.start = n->range.start
        kw.end   = n->range.start.with_offset(3)
        kb.fix(kw, "const", "bind it 'const'")
        if rd != &null {
            kb.note(rd->range.start, type_declared_here())->child_first(
                unwrap!(rd)->range,
            )
        }

        kb.emit()
        vd->poison()
        self.n_errored += 1
        return out
    }

    /// The scrutinee of a match, a statement's or an expression's. A tuple
    /// literal there is never built (_walk_tuple_literal).
    prot fn _walk_scrutinee(self, scrut: *Expr) {
        var *saved? = self._unbuilt_tuple
        self._unbuilt_tuple = self._tu.strip_parens(scrut)
        self.dispatch_expr(scrut)
        self._unbuilt_tuple = saved
    }

    /// The cases of a match over `scrut`, each an arm from the state the
    /// scrutinee left; the match leaves the join of the arms' exits. A guard
    /// that fails falls through to the next case whose pattern matches the
    /// same value, so each later arm whose patterns may overlap the guarded
    /// arm's (PatternSpace::may_overlap) is reached from the guard's false
    /// state too. `value`: the match yields its arms' values (_match_case).
    prot fn _match_arms(self,
                        cases: *FrozenList<Statements::MatchCase>,
                        scrut: *Expr?,
                        value: bool) {
        var falls: [MoveState]
        var from:  [usize]
        var ps                 = PatternSpace(self.sc)
        self._arms_start()
        for var i: usize = 0; i < cases->size(); ++i {
            var *mc = cases->get(i)
            self._arm_begin()
            for var k: usize = 0; k < falls.size(); ++k {
                if self._cases_may_overlap(&ps, cases->get(from[k]), mc) {
                    self._st = move_join(self._st, falls[k])
                }
            }

            var f = MoveState()
            if self._match_case(mc, scrut, value, &f) {
                falls.push(f)
                from.push(i)
            }

            self._arm_end()
        }

        self._arms_finish(false)
    }

    /// One case of a match over `scrut`: its patterns' binders are recorded
    /// against `scrut`, and in a match that yields a value (`value`) an arm
    /// whose value is a binder transfers it out of the match. A guard is a
    /// condition: the arm runs on its true state, and its false state is
    /// written to `fallen`. True when the case has a guard.
    priv fn _match_case(self,
                        mc:     *Statements::MatchCase,
                        scrut:  *Expr?,
                        value:  bool,
                        fallen: *MoveState) -> bool {
        var *saved? = self._pattern_scrut
        self._pattern_scrut = scrut
        self._pattern_on    = scrut
        for var i: usize = 0; i < mc->patterns.size(); ++i {
            if self.stop {
                break
            }

            self._dispatch_pattern(*mc->patterns.get(i))
        }

        self._pattern_scrut = saved
        if self.stop {
            return false
        }

        var guarded = mc->guard != &null
        if guarded {
            var *outer? = self._guard_scrut
            self._guard_scrut = scrut
            var r = self._cond(mc->guard)
            self._guard_scrut = outer
            *fallen           = r.f
            self._st          = r.t
        }

        if mc->body != &null {
            self.dyn()->dispatch_stmt(mc->body)
        }

        if mc->expression != &null {
            self.dispatch_expr(mc->expression)
            if value && !self._yield_binder(unwrap!(mc->expression)) {
                self._if_arm(mc->expression, "match")
            }
        }

        return guarded
    }

    /// `case .V(var x) => x`: the arm's value is a binder. One whose type
    /// moves is transferred out of the match (MatchLowering moves a binder
    /// that holds a value of its own); one that borrows moves only out of
    /// a match that owns its scrutinee (_take_payload), and is a copy its
    /// type cannot make otherwise. False when `e` is not one of the
    /// match's binders: the arm is then an ordinary value arm (_if_arm).
    priv fn _yield_binder(self, e: *Expr) -> bool {
        var *x? = self._tu.strip_parens(e)
        if x == &null || x->is_poisoned() || !isa<NamedIdentExpr>(x) {
            return false
        }

        var *vd? = dyn_cast_if_present<VariableDecl>(
            cast<NamedIdentExpr>(x)->resolved_decl,
        )

        if vd == &null || self._match_binders.count(vd as usize as u64) == 0 {
            return false
        }

        if vd->borrow_inst || !moves_on_pass(self.sc, e->type_) {
            return true
        }

        if !vd->borrows && vd->storage != StorageClass::Const {
            return true
        }

        self._transfer(e, "out of the match")
        return true
    }

    /// The match over `s` owns it, so a binder may take its payload: a
    /// temporary, bound by value into the match's own local, or a local
    /// or by-value parameter of the body, read in place and left
    /// moved-from. A tuple literal is never built (each element is its own
    /// column) and anything else is storage the match does not own.
    priv fn _owned_scrutinee(self, s: *Expr) -> bool {
        var *x? = self._tu.strip_parens(s)
        if x == &null || isa<Expressions::TupleLiteralExpr>(x) {
            return false
        }

        if x->value_category != Expr::ValueCategory::LValue {
            return true
        }

        // A `const` parameter is a by-value one C++ receives by `const T&`.
        return self._returned_local(x) && !self._const_place(x)
    }

    /// A transfer of `bb`, a borrowing match binder: when its match owns
    /// the scrutinee the binder takes the payload by move, and the
    /// scrutinee, if it is a binding, is moved-from from here on. False
    /// when the match does not own it, and in the guard of its own case:
    /// the transfer stays a copy.
    prot fn _take_payload(self, bb: *VariableDecl) -> bool {
        var it = self._binder_scrut.find(bb as usize as u64)
        if it == self._binder_scrut.end() {
            return false
        }

        var *s = unsafe (it->second as usize as unsafe *Expr as *Expr)
        if s == self._guard_scrut || !self._owned_scrutinee(s) {
            return false
        }

        var seen = false
        for var i: usize = 0; i < self._taken.size(); ++i {
            if self._taken[i] == bb {
                seen = true
                break
            }
        }

        if !seen {
            self._taken.push(bb)
        }

        // A scrutinee already reported (read after a move) is not moved
        // again: one error for the one mistake.
        var *sx? = self._tu.strip_parens(s)
        if unwrap!(sx)->value_category == Expr::ValueCategory::LValue && !unwrap!(sx)->is_poisoned() {
            var nm = self.sc->ctx->get_spelling(bb->name)
            self._mark(
                s,
                f"by the match, whose binder '{nm}' takes its payload",
                MoveKind::Transfer,
            )
        }

        return true
    }

    /// The binders _take_payload moved out of their match take the payload
    /// by move. Written only once every body is walked: every rule that ran
    /// during the walk read these binders as the borrows PatternTyping made
    /// them.
    prot fn _settle_taken(self) {
        for var i: usize = 0; i < self._taken.size(); ++i {
            self._taken[i]->borrows       = false
            self._taken[i]->moves_payload = true
        }
    }

    /// Can one value reach both `a` and `b`? A case with no pattern (`default`)
    /// matches every value; a case's patterns are alternatives.
    priv fn _cases_may_overlap(self,
                               ps: *PatternSpace,
                               a:  *Statements::MatchCase,
                               b:  *Statements::MatchCase) -> bool {
        if a->is_default || b->is_default || a->patterns.size() == 0 || b->patterns.size() == 0 {
            return true
        }

        for var i: usize = 0; i < a->patterns.size(); ++i {
            for var k: usize = 0; k < b->patterns.size(); ++k {
                if ps->may_overlap(*a->patterns.get(i), *b->patterns.get(k)) {
                    return true
                }
            }
        }

        return false
    }
}
