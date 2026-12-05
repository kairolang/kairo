/// --- The Kairo Project ------------------- Sema/Check/Move/Closures.k --- ///
///
///   MoveCheck, part: closures. Captures are reads in the ENCLOSING body (a
///   moved-from binding cannot be captured); the closure body is its own body.
///   A closure with a MOVE capture is a move-only `fn` value: a local holding
///   one is tracked (MoveState::move_fns), and a copy of it, or of a by-value
///   `fn` parameter a call hands one to, is an error naming the capture.
///
///   \par Copies of a move-only fn value
///     A closure that captures a MOVE value by copy holds it by move, and a
///     copy of the `fn` value holding it traps at run time: the type `fn() ->
///     T` is COPY and cannot say the value is not. A copy this walk can see is
///     SC182E with the `std::move(...)` fix-it; one it cannot (a value from a
///     field, a call, another TU) still traps.
///
///   \par Boundary
///     Called by the class's traverse_closure_expr hook, Calls.k, Inits.k,
///     Assign.k and Transfers.k. Saves and restores the per-body state as
///     Bodies.k does; writes `_caps`, `_mfn_*`, `_pcopy_*`.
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

import AST::DeclFacts::decl_name
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    FnModifier,
    FunctionDecl,
    MOVE_ON_RETURN,
    ParamDecl,
    VariableDecl,
}
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::Node::Types::FunctionPointerType
import AST::ParamMode::ParamMode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::Move::Bodies
import Sema::Check::Move::Disarm
import Sema::Check::Move::Exits
import Sema::Check::Move::Marks
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Places
import Sema::Check::Move::Places::MovePlace
import Sema::Check::Move::Reads
import Sema::Check::Move::Report
import Sema::Check::Move::Returns
import Sema::Check::Move::State::{
    MoveKind,
    MovedPart,
}

extend MoveCheck {
    /// Captures are reads in the ENCLOSING body (a moved-from binding cannot
    /// be captured); the closure body is its own body. The captures are
    /// ClosureCaptures' list, the implicit ones included, each read at its
    /// first use (a named one at its name in the list); a Move capture
    /// (ownership.md: a MOVE value captured by copy is moved in) then
    /// leaves the binding moved-from here.
    prot fn _walk_closure(self, n: *Expressions::ClosureExpr) -> *Expressions::ClosureExpr {
        if n == &null {
            return n
        }

        if self._walkup_closure_expr(n) == false {
            return n
        }

        if n->caps_resolved {
            for var i: usize = 0; i < n->held.size(); ++i {
                var m    = n->held[i].mode
                var *at? = n->held[i].first_use
                if m == Expressions::CaptureMode::Receiver || at == &null {
                    continue
                }

                self._read(at)
            }

            for var i: usize = 0; i < n->held.size(); ++i {
                var cm = n->held[i].mode
                if (cm == Expressions::CaptureMode::Ptr || cm == Expressions::CaptureMode::ConstPtr)
                    && n->held[i].decl != &null {
                    self._addr.insert((if (n->held[i].decl != null) => (unwrap!(n->held[i].decl) as usize) else => (0 as usize)) as u64)
                    self._ends.spoil(n->held[i].decl)
                }
            }

            for var i: usize = 0; i < n->held.size(); ++i {
                var *use? = n->held[i].first_use
                if n->held[i].mode == Expressions::CaptureMode::Copy
                    && use != &null
                    && self._st.holds_move_fn(n->held[i].decl) {
                    self._move_fn_copy_error(
                        unwrap!(use),
                        f"the closure captures '{self.sc->ctx->get_spelling(unwrap!(use)->name)}' by copy",
                        false,
                    )
                }
            }

            for var i: usize = 0; i < n->held.size(); ++i {
                var *use? = n->held[i].first_use
                if n->held[i].mode == Expressions::CaptureMode::Copy
                    && use != &null
                    && use->type_ != &null {
                    self._deprecated_copy(
                        use->range,
                        use->type_,
                        f"the closure captures '{self.sc->ctx->get_spelling(use->name)}' by copy",
                        &null,
                    )
                }
            }

            for var i: usize = 0; i < n->held.size(); ++i {
                if n->held[i].mode != Expressions::CaptureMode::Move {
                    continue
                }

                var *d? = n->held[i].decl
                n->held.get(i)->disarms = false
                if !self._tracked(d) {
                    continue
                }

                // The capture is move-constructed where the closure is
                // built (the lambda in its heap slot, `new auto(...)`):
                // for a local of this body it is a real transfer. Its site
                // is the capture row, not `first_use`, which is a node of
                // the closure's body (a move of the closure's own member
                // there is not this local's).
                if isa_and_present<VariableDecl>(d) && self._ends.is_cand(d) {
                    var ok = self._fin_depth == 0 && self._uneval == 0
                    self._ends.captured_at(d, n, i, ok)
                    self._must_disarm(d, ok)
                }

                var mp = MovedPart()
                mp.d    = unwrap!(d)
                mp.path = ""
                mp.shown = self.sc->ctx->get_spelling(
                    unwrap!(n->held[i].first_use)->name,
                )

                mp.at   = unwrap!(n->held[i].first_use)->range
                mp.how  = "into the closure that captures it"
                mp.kind = MoveKind::Capture
                self._mark_part(mp)
            }
        } else {
            for var i: usize = 0; i < n->captures.size(); ++i {
                var *cap = n->captures.get(i)
                if cap->name != &null {
                    self.dispatch_expr(cap->name)
                }
            }
        }

        // A closure's demoted moves stay on the enclosing function's reuse
        // rows: the function, not the closure, is what an instance judges.
        var saved       = self._enter_body()
        var *saved_fn?  = self._fn
        var saved_caps  = move(self._caps)
        var saved_out   = move(self._out)
        var saved_hits  = move(self._out_hits)
        var saved_when  = move(self._out_when)
        var saved_pty   = self._out_pty.copy()
        var saved_pany  = move(self._out_pany)
        var saved_exits = self._exits
        var saved_bp    = self._body_panics
        var saved_cbr   = self._body_refusal.copy()
        self._body_panics = ((n->modifiers as u16) & (FnModifier::IsPanic as u16)) != 0
        // As _fn_refusal: no exit is walked at an `await`.
        if ((n->modifiers as u16) & (FnModifier::IsAsync as u16)) != 0 {
            self._body_refusal = "it is a local of an 'async' closure"
        }

        self._fn       = &null
        self._caps     = []
        self._out      = []
        self._out_hits = []
        self._out_when = []
        self._out_pty.clear()
        self._out_pany = []
        self._exits    = 0
        if n->caps_resolved {
            for var i: usize = 0; i < n->held.size(); ++i {
                var cm = n->held[i].mode
                if (cm == Expressions::CaptureMode::Ptr || cm == Expressions::CaptureMode::Receiver)
                    && n->held[i].decl != &null {
                    self._caps.push(unwrap!(n->held[i].decl))
                }
            }
        }

        for var i: usize = 0; i < n->params.size(); ++i {
            self.dyn()->dispatch_decl(*n->params.get(i))
        }

        if n->body_block != &null {
            self._traverse_block(unwrap!(n->body_block))
        }

        if n->body_expr != &null {
            self.dispatch_expr(n->body_expr)
            // ExprBodyDesugar's closure test: the resolved return type.
            if !n->is_noreturn && !self._is_void(n->return_type) {
                self._return_value(n->body_expr)
            }
        }

        self._exit(MOVE_ON_RETURN)
        self._returning = &null
        self._settle_locals(&null)
        var left = move(self._out)
        self._fn           = saved_fn
        self._caps         = saved_caps
        self._out          = saved_out
        self._out_hits     = saved_hits
        self._out_when     = saved_when
        self._out_pty      = saved_pty
        self._out_pany     = saved_pany
        self._exits        = saved_exits
        self._body_panics  = saved_bp
        self._body_refusal = saved_cbr
        self._leave_body(saved)
        // The closure may run at any time from here on, and its body leaves
        // these moved-from: the captured storage is moved-from once the
        // closure exists.
        for var i: usize = 0; i < left.size(); ++i {
            var mp = left[i].copy()
            // A `|*x|` capture is a pointer to `x` in the body: what it
            // points at there is `x` here.
            if mp.segs.size() > 0 && mp.segs[0] == &null {
                var pl = MovePlace()
                pl.d     = mp.d
                pl.shown = self._tu.decl_name(mp.d)
                for var k: usize = 1; k < mp.segs.size(); ++k {
                    if mp.segs[k] == &null {
                        pl.through()
                    } else {
                        pl.field(self._tu.decl_name(mp.segs[k]), mp.segs[k])
                    }
                }

                mp.path  = pl.path.copy()
                mp.shown = pl.shown.copy()
                mp.segs  = pl.segs
            }

            mp.has_via = true
            mp.via     = mp.at
            mp.at      = n->range
            mp.elem    = ""
            mp.how     = "by the closure that captures it"
            mp.kind    = MoveKind::ClosureLeaves
            self._mark_part(mp)
        }

        return n
    }

    /// The first MOVE capture of `c`, or usize(-1).
    priv fn _move_capture(self, c: *Expressions::ClosureExpr?) -> usize {
        if c == &null || !c->caps_resolved {
            return usize::MAX
        }

        for var i: usize = 0; i < c->held.size(); ++i {
            if c->held[i].mode == Expressions::CaptureMode::Move && c->held[i].first_use != &null {
                return i
            }
        }

        return usize::MAX
    }

    /// The closure with a MOVE capture `e` evaluates to, as far as this walk
    /// sees: such a closure written there, or a local that holds one.
    priv fn _move_fn_of(self, e: *Expr?) -> *Expressions::ClosureExpr? {
        var *x? = self._tu.strip_parens(e)
        if x == &null {
            return &null
        }

        if isa<Expressions::ClosureExpr>(x) {
            var *c = cast<Expressions::ClosureExpr>(x)
            return if (self._move_capture(c) != usize::MAX) => (c) else => &null
        }

        if !isa<NamedIdentExpr>(x) {
            return &null
        }

        var *d? = cast<NamedIdentExpr>(x)->resolved_decl
        if !self._st.holds_move_fn(d) {
            return &null
        }

        for var i: usize = 0; i < self._mfn_d.size(); ++i {
            if self._mfn_d[i] == d {
                return self._mfn_c[i]
            }
        }

        return &null
    }

    /// The local `d` now holds what `src` evaluates to (a declaration or a
    /// whole assignment, after MoveState::clear took the old value out).
    prot fn _hold_move_fn(self, d: *Decl, src: *Expr?) {
        var *c? = self._move_fn_of(src)
        if c == &null || !isa<VariableDecl>(d) || self._st.dead {
            return
        }

        self._st.move_fns.push(d)
        for var i: usize = 0; i < self._mfn_d.size(); ++i {
            if self._mfn_d[i] == d {
                self._mfn_c[i] = unwrap!(c)
                return
            }
        }

        self._mfn_d.push(d)
        self._mfn_c.push(unwrap!(c))
    }

    /// A transfer that copies `e`: SC182E when `e` names a local holding a
    /// closure with a MOVE capture. A by-value `fn` parameter's first copy
    /// is recorded for the call sites (_move_fn_to_copier). True when
    /// reported.
    prot fn _move_fn_copy(self, e: *Expr?, const how: string) -> bool {
        var *x? = self._tu.strip_parens(e)
        if e == &null
            || !isa_and_present<NamedIdentExpr>(x)
            || unwrap!(x)->value_category != Expr::ValueCategory::LValue
            || e->is_poisoned() {
            return false
        }

        var *d? = cast<NamedIdentExpr>(unwrap!(x))->resolved_decl
        var *p? = dyn_cast_if_present<ParamDecl>(d)
        if p != &null && !p->is_self && p->mode == ParamMode::Value {
            var *ft? = dyn_cast_if_present<FunctionPointerType>(
                canon_unqual(p->type_),
            )

            if ft != &null && !ft->is_raw && self._copy_of_param(unwrap!(p)) == &null {
                self._pcopy_p.push(unwrap!(p))
                self._pcopy_e.push(unwrap!(e))
            }

            return false
        }

        if self._move_fn_of(e) == &null {
            return false
        }

        return self._move_fn_copy_error(
            unwrap!(e),
            f"the transfer {how} copies it",
            true,
        )
    }

    /// The first copy of the by-value `fn` parameter `p` in its body, when
    /// the body has been walked.
    priv fn _copy_of_param(self, p: *ParamDecl) -> *Expr? {
        for var i: usize = 0; i < self._pcopy_p.size(); ++i {
            if self._pcopy_p[i] == p {
                return self._pcopy_e[i]
            }
        }

        return &null
    }

    /// SC182E at `e`, a read of a local holding a closure with a MOVE
    /// capture that `why` copies; `fix` offers `std::move(...)`, the hand-off
    /// that leaves the local moved-from.
    priv fn _move_fn_copy_error(self, e: *Expr, const why: string, fix: bool) -> bool {
        var *c? = self._move_fn_of(e)
        if c == &null {
            return false
        }

        var shown = self._spelled(unwrap!(self._tu.strip_parens(e)))
        var ts    = self._tu.str(self._tu.as_value(e->type_))
        var b = self.sc->diag->report(
            DiagID::SC182E,
            e->range.start,
            f"cannot copy a value of type '{ts}': '{shown}' holds a closure with a capture that can only be moved",
        )

        b.first(e->range)
        b.note(e->range.start, why)
        if fix {
            self._move_fix(&b, e, shown)
        }

        self._move_capture_note(&b, unwrap!(c))
        b.emit()
        e->poison()
        self.n_errored += 1
        return true
    }

    /// The `std::move(...)` fix-it on `b` around `e` (shown as `shown`).
    priv fn _move_fix(self, b: *DiagBuilder, e: *Expr, const shown: string) {
        b->note(
            e->range.end,
            f"hand the closure off with 'std::move({shown})' (from 'import std'); '{shown}' is moved-from after it",
        )

        b->child_fix(
            SourceRange(e->range.start, e->range.start),
            "std::move(",
            "move it",
        )

        b->child_fix(SourceRange(e->range.end, e->range.end), ")", "move it")
    }

    /// The note at the MOVE capture of `c` on `b`.
    priv fn _move_capture_note(self, b: *DiagBuilder, c: *Expressions::ClosureExpr) {
        var *use? = c->held[self._move_capture(c)].first_use
        var name  = self.sc->ctx->get_spelling(unwrap!(use)->name)
        var ts    = self._tu.str(self._tu.as_value(unwrap!(use)->type_))
        b->note(
            unwrap!(use)->range.start,
            f"the closure captures '{name}' by copy, and its type '{ts}' can only be moved, so the closure holds it by move",
        )->child_first(unwrap!(use)->range)
    }

    /// The argument `e` of a call to `f` binds the parameter `p`: when `e` is
    /// a closure with a MOVE capture written there and `f`'s body copies
    /// `p`, SC182E at `e`, with the `std::move(...)` fix-it at the copy.
    prot fn _move_fn_to_copier(self, e: *Expr, p: *ParamDecl, f: *FunctionDecl) {
        if e->is_poisoned() || p->mode != ParamMode::Value {
            return
        }

        var *x? = self._tu.strip_parens(e)
        if !isa_and_present<Expressions::ClosureExpr>(x) {
            return
        }

        var *c   = cast<Expressions::ClosureExpr>(unwrap!(x))
        var *at? = self._copy_of_param(p)
        if self._move_capture(c) == usize::MAX || at == &null {
            return
        }

        var pn = self._tu.param_name(p)
        var ts = self._tu.str(self._tu.as_value(e->type_))
        var b = self.sc->diag->report(
            DiagID::SC182E,
            e->range.start,
            f"cannot copy a value of type '{ts}': this closure has a capture that can only be moved, and '{self._tu.decl_name(f)}' copies its parameter '{pn}'",
        )

        b.first(e->range)
        b.note(unwrap!(at)->range.start, f"'{pn}' is copied here")->child_first(unwrap!(at)->range)
        self._move_fix(&b, unwrap!(at), pn)
        self._move_capture_note(&b, c)
        b.emit()
        e->poison()
        self.n_errored += 1
    }

    /// No return type at all, or `void` / `!` (ExprBodyDesugar::_is_void).
    priv fn _is_void(self, t: *Type?) -> bool {
        if t == &null || t->canonical == &null {
            return true
        }

        var *c? = canon_unqual(t->canonical)
        if c == &null || !isa<BuiltinType>(c) {
            return false
        }

        var k = cast<BuiltinType>(c)->builtin
        return k == BuiltinKind::Void || k == BuiltinKind::Never
    }
}
