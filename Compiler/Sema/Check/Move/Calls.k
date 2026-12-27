/// --- The Kairo Project ---------------------- Sema/Check/Move/Calls.k --- ///
///
///   MoveCheck, part: one call. The callee and its receiver, then the arguments
///   in the order C++ evaluates them, each passed as its parameter takes it
///   (Args.k); what the callee leaves moved-from in the caller's storage
///   (Callees.k), applied by the context the call is in (Conds.k); a call that
///   may panic takes the panic path (Panics.k). An argument that names a whole
///   local and may hand its storage to the callee is a hand site
///   (SemaContext::hand_sites), taken back when the call's result builds the
///   local again (_unhand) or when the local's address is taken anywhere
///   (_settle_hands).
///
///   \par Which parameter
///     The callee is the promoted decl (CallTyping wrote it) or a fn-pointer
///     type. Arguments map positionally, skipping a bound receiver, by name for
///     named arguments, and from the last one behind a pack expansion
///     (arg_place_or); a pack tail is by value.
///
///   \par Boundary
///     Called by Exprs.k (CallExpr), Assign.k and Inits.k (_open_list). Writes
///     the hand log, `_list_mark`, `_no_must`, `_pass_call` / `_pass_fn`,
///     `_handoff`, `_split*`; SemaContext::hand_sites.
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

import AST::DeclFacts::{
    decl_is_cxx_handoff,
    param_is_plain_value,
    peel_ref,
    type_may_be_destructive,
}
import AST::ExprFacts::{
    arg_place_or,
    callee_binds_receiver,
    callee_expr_decl,
    subscript_of,
}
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
    isa_and_present,
}
import AST::Node::Declarations::{
    FunctionDecl,
    MOVE_ON_PANIC,
    MOVE_ON_RETURN,
    ParamDecl,
}
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::ChainExpr
import AST::Node::Types::FunctionPointerType
import AST::ParamMode::ParamMode
import AST::Visitor::RecursiveASTVisitor::named_call_arg_value
import Diagnostic::Registry::DiagID
import Optimize::LocalDisposition::destructive_type
import Sema::Check::ClassLifecycle::{
    LifecycleTri,
    moves_on_pass,
}
import Sema::Check::EffectPropagation::{
    PanicKnown,
    panic_call_receiver,
    panic_call_set,
    panic_home,
    panic_set_of_fn_type,
}
import Sema::Check::Move::Args
import Sema::Check::Move::Callees
import Sema::Check::Move::Closures
import Sema::Check::Move::Conds
import Sema::Check::Move::Disarm
import Sema::Check::Move::Frames::CallMarks
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Panics
import Sema::Check::Move::Places
import Sema::Check::Move::Report
import Sema::Check::Move::State::MoveKind
import Sema::Check::Move::Transfers
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Resolve::ConversionHop::ConversionHop
import Support::NullAddr::is_null_addr

extend MoveCheck {
    /// An operand list opens here (_list_mark); returns what to put back
    /// in _list_mark where it closes.
    prot fn _open_list(self) -> usize {
        var outer = self._list_mark
        if outer == usize::MAX {
            self._list_mark = self._ends.clock
        }

        return outer
    }

    prot fn _call(self, n: *Expressions::CallExpr) {
        // Only this call is the condition, not one inside its operands.
        var split = self._split_req
        self._split_req = false
        var *saved_ip? = self._in_place
        self._in_place = self._receiver_in_place(n)
        if !is_null_addr(n->callee) {
            self.dispatch_expr(n->callee)
        }

        self._in_place = saved_ip

        var *f? = dyn_cast_if_present<FunctionDecl>(callee_expr_decl(n->callee))
        // A constructor call's callee names the TYPE; the constructor X
        // selected is on the call. Its parameters are what `@move` (stamped
        // onto a transfer constructor's `other` by ClassLifecycle) is read
        // from, so without this `X(h)` through `@move fn X` never moves `h`.
        var is_ctor = n->ctor_decl != &null && isa_and_present<FunctionDecl>(n->ctor_decl)
        if is_ctor {
            f = cast<FunctionDecl>(unwrap!(n->ctor_decl))
        }

        var fp: *FunctionPointerType? = null
        if f == &null && !is_null_addr(n->callee) && n->callee->type_ != &null {
            var *t? = canon_unqual(
                self._tu.strip_nullable(peel_ref(n->callee->type_)),
            )

            if t != &null && isa<FunctionPointerType>(t) {
                fp = cast<FunctionPointerType>(t)
            }
        }

        // The parameter view a positional argument indexes: the declared
        // params minus a receiver bound through `obj.m(...)`.
        var view: [*ParamDecl]
        if f != &null {
            // A constructor's `self` is the object being built, never an argument.
            var bound_recv = is_ctor || f->is_method() && callee_binds_receiver(n->callee)
            for var i: usize = 0; i < f->params.size(); ++i {
                var *p = f->params[i]
                if is_null_addr(p) {
                    continue
                }

                if p->is_self && bound_recv {
                    continue
                }

                view.push(p)
            }
        }

        // The places this call borrows (a `const` or `@inout` argument, the
        // receiver of a method), live when borrowed: another argument that
        // moves one leaves the callee reading a moved-from value.
        var borrowed: [*Expr]
        if f != &null && !is_ctor && f->is_method() && !is_null_addr(n->callee) {
            var *ch? = dyn_cast_if_present<ChainExpr>(
                self._tu.strip_parens(n->callee),
            )

            if ch != &null && callee_binds_receiver(n->callee) {
                self._note_borrow(ch->base, &borrowed)
                // Outside a `finally` the call is an error once the
                // receiver moved.
                if self._fin_depth > 0 && !ConversionHop::const_self(unwrap!(f)) {
                    self._stored_after_move(self._place(ch->base).d)
                }
            }
        }

        var bound_p:      [*ParamDecl]
        var bound_e:      [*Expr]
        var pos:          usize        = 0
        var saved_handoff              = self._handoff
        self._handoff = decl_is_cxx_handoff(f, self.sc->ctx)
        // C++ evaluates named arguments in parameter order, and the
        // arguments of a `?.` call only when the receiver is not null.
        var optional = self._optional_callee(n->callee)
        var no_must  = optional
        for var i: usize = 0; i < n->args.size(); ++i {
            if !is_null_addr(n->args[i]) && named_call_arg_value(n->args[i]) != &null {
                no_must = true
            }
        }

        if no_must {
            self._no_must += 1
        }

        var leaves0                 = self._leaves
        var hand_e:    [*Expr]
        var hand_p:    [*ParamDecl]
        var outer_list              = self._open_list()
        for var i: usize = 0; i < n->args.size(); ++i {
            var *a = n->args[i]
            if is_null_addr(a) {
                continue
            }

            var *value? = named_call_arg_value(a)
            var *e      = if (value != &null) => (value) else => a

            var mode             = ParamMode::Value
            var p:   *ParamDecl? = null
            if f != &null {
                if value != &null {
                    // The label is on the NamedArgExpr itself: a named argument is that node,
                    // not an AssignOperatorExpr whose operator is `:`. Casting the argument to
                    // an lhs would read the name's bytes as an lhs pointer, which UBSan reports
                    // as a misaligned downcast.
                    var nm = self.sc->ctx->get_spelling(
                        cast<Expressions::NamedArgExpr>(a)->name,
                    )

                    for var j: usize = 0; j < view.size(); ++j {
                        if self._tu.param_name(view[j]) == nm {
                            p = view[j]
                            break
                        }
                    }
                } else if arg_place_or(n->args, i, unwrap!(f), view, pos) < view.size() {
                    p = view[arg_place_or(n->args, i, unwrap!(f), view, pos)]
                    pos += 1
                } else if view.size() > 0 { // an imported pack leaves FunctionDecl::is_variadic false (DeclImport), so look at the params.
                    // The pack tail: every argument past the pack's own position is the
                    // pack's (it forwards, see _pass), so name the pack parameter.
                    for var j: usize = 0; j < view.size(); ++j {
                        if view[j]->is_pack {
                            p = view[j]
                        }
                    }
                }

                if p != &null {
                    mode = p->mode
                }
            } else if fp != &null {
                if i < fp->modes.size() {
                    mode = fp->modes[i]
                }
            }

            // `&x` committed as the `@inout` marker (a Kairo `@inout`, or a
            // C++ `T&` read as one) borrows; it moves nothing.
            var *mk? = dyn_cast_if_present<Expressions::UnaryOperatorExpr>(
                self._tu.strip_parens(e),
            )

            if mk != &null && mk->is_mode_marker {
                mode = ParamMode::Inout
            }

            // A `const` parameter reads its argument where it is, unless the
            // argument becomes the parameter's `T?` (_wraps_arg).
            var *saved_pc? = self._pass_call
            var *saved_pf? = self._pass_fn
            self._pass_call = n
            self._pass_fn   = f
            var reads = p != &null && p->is_const && !self._wraps_arg(e, unwrap!(p), f)
            self._pass_call = saved_pc
            self._pass_fn   = saved_pf

            var *saved_arg_ip? = self._in_place
            if reads {
                self._in_place = self._tu.strip_parens(e)
            }

            self.dispatch_expr(e) // reads inside the argument, in order.
            self._in_place = saved_arg_ip
            // A call Sema could not resolve (SC064E ambiguous, no viable candidate)
            // has no selected parameter to bind: its by-value default would
            // report a copy that no parameter makes.
            if n->is_poisoned() && f == &null && fp == &null {
                continue
            }

            self._pass_call = n
            self._pass_fn   = f
            if mode == ParamMode::Value
                && param_is_plain_value(p)
                && e->type_ != &null
                && !e->is_poisoned()
                && self._same_type(self._pass_dest(unwrap!(p)), e->type_)
                && (destructive_type(self.sc, e->type_) == LifecycleTri::Yes
                    || type_may_be_destructive(e->type_)) {
                // the storage handed over is the identity cast's operand,
                // the place MoveCheck moves (_transfer_checked)
                hand_e.push(unwrap!(self._through_identity(e)))
                hand_p.push(unwrap!(p))
            }

            self._pass(e, p, mode, f)
            self._pass_call = saved_pc
            self._pass_fn   = saved_pf
            if p != &null {
                bound_p.push(p)
                bound_e.push(e)
            } else if value == &null && f != &null && unwrap!(f)->ffi_c_variadic {
                // A C `...` argument binds no parameter; the list ends with
                // these, past the last parameter (_call_cxx).
                bound_e.push(e)
            }

            if mode == ParamMode::Inout || reads {
                self._note_borrow(e, &borrowed)
            }
        }

        self._list_mark = outer_list
        self._handoff   = saved_handoff
        if no_must {
            self._no_must -= 1
        }

        // An argument may hand its storage to the callee only when nothing
        // leaves between its evaluation and the call: no argument met a
        // point the walk leaves the expression at, each is evaluated where
        // it is written, on every path, and no default is added later.
        if !self._no_hand
            && !no_must
            && self._no_must == 0
            && self._fin_depth == 0
            && self._uneval == 0
            && self._leaves == leaves0
            && f != &null
            && !n->is_poisoned()
            && pos >= view.size()
            && !self._in_cxx_try() {
            for var i: usize = 0; i < hand_e.size(); ++i {
                self.sc->hand_sites[hand_e[i] as usize as u64] = hand_p[i] as usize as u64
                var pl = self._place(hand_e[i])
                if pl.d != &null && pl.whole && pl.path.size() == 0 && !pl.elem {
                    self._hand_log_e.push(hand_e[i])
                    self._hand_log_d.push(pl.d)
                }
            }
        }

        self._moved_while_borrowed(borrowed)
        var cm = CallMarks{}
        if f != &null && !n->is_poisoned() {
            cm = self._call_leaves(n, f, is_ctor, bound_p, bound_e)
            for var i: usize = 0; i < bound_p.size(); ++i {
                self._move_fn_to_copier(bound_e[i], bound_p[i], unwrap!(f))
            }
        }

        var panics = !is_ctor && self._may_panic(f, fp)
        for var i: usize = 0; i < cm.when.size(); ++i {
            if (cm.when[i] & MOVE_ON_PANIC) != 0 {
                panics = true
            }
        }

        if panics {
            // Only a declared set is read: an inferred one is solved after
            // this pass, at the panic-set barrier.
            var set:  [*Type]
            var known         = false
            if f != &null {
                var *h? = panic_home(f)
                if f->where_lead == &null && h != &null && h->has_panic_set() {
                    known = panic_call_set(
                        &self._tu,
                        f,
                        n,
                        panic_call_receiver(&self._tu, n, f),
                        &set,
                    ) == PanicKnown::Set
                }
            } else if fp != &null && !is_null_addr(n->callee) {
                known = panic_set_of_fn_type(&self._tu, n->callee->type_, &set) == PanicKnown::Set
            }

            self._panic_path_of(cm, known, set)
        }

        // The rest of the path is the call's return: a condition marks
        // each branch with the returns that reach it.
        if split {
            self._split      = cm.copy()
            self._split_done = true
        } else {
            if n == self._link_call && !self._st.dead {
                self._link_from(n, cm)
            }

            self._apply(cm, MOVE_ON_RETURN)
        }

        // `-> !`, `__builtin_trap()`, an imported `[[noreturn]]`: nothing
        // after the call runs, so whatever it moved is never read. A `?.`
        // call is not made when the receiver is null.
        if n->type_ != &null && self._tu.is_never(n->type_) && !optional {
            self._st.dead = true
        }
    }

    /// The arguments recorded from entry `from` of the hand log on that
    /// name `d` do not hand their storage over.
    prot fn _unhand(self, d: *Decl, from: usize) {
        for var k: usize = from; k < self._hand_log_e.size(); ++k {
            if self._hand_log_d[k] == d {
                self.sc->hand_sites.erase(self._hand_log_e[k] as usize as u64)
            }
        }
    }

    /// A binding whose address is taken anywhere keeps its storage to
    /// itself: a callee handed it would have a parameter that a pointer
    /// to the binding (another argument, a global, a field) still
    /// writes through, which no by-value parameter allows.
    prot fn _settle_hands(self) {
        for var i: usize = 0; i < self._hand_log_e.size(); ++i {
            if self._addr.count(self._hand_log_d[i] as usize as u64) != 0 {
                self.sc->hand_sites.erase(self._hand_log_e[i] as usize as u64)
            }
        }
    }

    /// `e`, a callee, is reached through `?.` / `?->`: the call is made only
    /// when the receiver is not null.
    priv fn _optional_callee(self, e: *Expr) -> bool {
        var *x? = self._tu.strip_parens(e)
        while x != &null {
            if isa<ChainExpr>(x) {
                if cast<ChainExpr>(x)->has_optional_chaining() {
                    return true
                }

                x = self._tu.strip_parens(cast<ChainExpr>(x)->base)
            } else if isa<Expressions::CallExpr>(x) {
                x = self._tu.strip_parens(
                    cast<Expressions::CallExpr>(x)->callee,
                )
            } else if subscript_of(x) != &null {
                // through an `unsafe` prefix written on the subscript too
                x = self._tu.strip_parens(unwrap!(subscript_of(x))->base)
            } else {
                return false
            }
        }

        return false
    }

    /// The receiver `n` reads only in place, or null: the object of a
    /// `const self` method called through `obj.m(...)`, reached from the
    /// chain's base through field reads alone (`(a ?? b).f.m()`).
    priv fn _receiver_in_place(self, n: *Expressions::CallExpr) -> *Expr? {
        if is_null_addr(n->callee) || n->ctor_decl != &null {
            return &null
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(callee_expr_decl(n->callee))
        if f == &null || !f->is_method() || !ConversionHop::const_self(unwrap!(f)) {
            return &null
        }

        var *ch? = dyn_cast_if_present<ChainExpr>(
            self._tu.strip_parens(n->callee),
        )

        if ch == &null
            || !callee_binds_receiver(n->callee)
            || !LowerSynth::field_steps(unwrap!(ch), unwrap!(ch)->steps.size() - 1, false) {
            return &null
        }

        return self._tu.strip_parens(unwrap!(ch)->base)
    }

    /// `e`, an argument the call borrows, is a live place of a MOVE type:
    /// appended to `out` (_moved_while_borrowed).
    priv fn _note_borrow(self, e: *Expr?, out: *[*Expr]) {
        // `&x` committed as the `@inout` marker borrows `x`.
        var *x?  = self._tu.strip_parens(e)
        var *mk? = dyn_cast_if_present<Expressions::UnaryOperatorExpr>(x)
        if mk != &null && mk->is_mode_marker {
            x = self._tu.strip_parens(mk->operand)
        }

        if x == &null || x->is_poisoned() || !moves_on_pass(self.sc, x->type_) {
            return
        }

        var pl = self._place(x)
        if pl.d != &null && pl.whole && self._st.overlap_of(pl.d, pl.path) == usize::MAX {
            out->push(x)
        }
    }

    /// A place one argument of a call borrows and a later argument moves:
    /// the callee reads it moved-from, so the call is an error at the
    /// borrowing argument, with the move as its note.
    priv fn _moved_while_borrowed(self, const borrowed: [*Expr]) {
        for var i: usize = 0; i < borrowed.size(); ++i {
            var *e = borrowed[i]
            if e->is_poisoned() || self._st.dead {
                continue
            }

            var pl = self._place(e)
            var k  = self._st.overlap_of(pl.d, pl.path)
            if k == usize::MAX || self._st.moved[k].kind == MoveKind::Unset {
                continue
            }

            var mp   = self._st.moved[k].copy()
            var name = self._spelled(unwrap!(self._tu.strip_parens(e)))
            var b = self.sc->diag->report(
                DiagID::SC379E,
                e->range.start,
                f"'{name}' is borrowed by this argument and moved by a later argument of the same call, so the call reads a moved-from value",
            )

            b.first(e->range)
            b.note(mp.at.start, f"'{mp.shown}' is moved here, {mp.how}")->child_first(
                mp.at,
            )

            if mp.site != &null && self._copies_itself(mp.site) {
                self._copy_fix(
                    &b,
                    mp.site,
                    f"'{mp.shown}' has a 'copy' method: write '{self._copy_text(mp.site)}' to pass a copy instead",
                    "copy it instead",
                )
            }

            b.emit()
            e->poison()
            self.n_errored += 1
        }
    }
}
