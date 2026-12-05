/// --- The Kairo Project --------------------- Sema/Check/Move/Bodies.k --- ///
///
///   MoveCheck, part: function bodies. A function body starts clean and leaves
///   nothing behind: its per-body state (BodyFlow) and exit records are saved,
///   cleared and restored around it, its parameters get their LocalEnds rows
///   (which by-value parameters C++ passes as `T&&`), and its locals are
///   settled once its walk ends. A body that may not disarm a move (a
///   constructor, an `eval` or constexpr function) says why (_fn_refusal).
///
///   \par Boundary
///     Called by the class's traverse_function_decl hook and by Callees.k,
///     which walks a callee first. Calls Exits.k at the body's end. Writes the
///     per-body fields (`_fn`, `_body_*`, `_no_hand`, `_caps`, `_out*`,
///     `_exits`, `_reuse_*`, `_inst_binders`, BodyFlow) and
///     FunctionDecl::move_reuse_site and binder_write_site.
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

import AST::AttrFacts::AttrFacts
import AST::DeclFacts::{
    decl_is_ctor,
    fn_keeps_value_params,
    param_is_plain_value,
    type_may_be_destructive,
    value_param_rule,
}
import AST::Node::Declarations::{
    FnBodyKind,
    FunctionDecl,
    MOVE_ON_RETURN,
    ParamOwner,
}
import Optimize::LocalDisposition::{
    LocalEnds,
    destructive_type,
    names_cxx_member_type,
}
import Sema::Check::ClassLifecycle::LifecycleTri
import Sema::Check::Move::Exits
import Sema::Check::Move::Frames::BodyFlow
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Scans::BinderWriteScan
import Sema::Check::Move::State::MoveState

extend MoveCheck {
    /// A function body starts clean and leaves nothing behind.
    prot fn _walk_function(self, n: *FunctionDecl) -> *FunctionDecl {
        if n == &null {
            return n
        }

        // Once: a call met earlier may have walked it already.
        if self._walked.count(n as usize as u64) != 0 {
            return n
        }

        self._walked.insert(n as usize as u64)
        var refusal     = self._fn_refusal(n)
        var saved_bp    = self._body_panics
        var *saved_fn?  = self._fn
        var saved_caps  = move(self._caps)
        var saved_out   = move(self._out)
        var saved_hits  = move(self._out_hits)
        var saved_when  = move(self._out_when)
        var saved_pty   = self._out_pty.copy()
        var saved_pany  = move(self._out_pany)
        var saved_exits = self._exits
        var *saved_asg? = self._assigning
        var saved_hl    = self._pending_has_label
        var saved_label = self._pending_label
        var *saved_ret? = self._ret_expr
        var saved_br    = self._body_refusal.copy()
        var saved_nh    = self._no_hand
        self._body_refusal = refusal
        self._no_hand = n->is_async() || n->is_eval() || n->is_constexpr() || !n->no_unwind
        self._fn          = n
        self._body_panics = n->is_panic()
        self._caps        = []
        self._out         = []
        self._out_hits    = []
        self._out_when    = []
        self._out_pty.clear()
        self._out_pany          = []
        self._exits             = 0
        self._assigning         = &null
        self._pending_has_label = false
        self._ret_expr          = &null
        // `fn f(p: Pair) -> Str = p.a` is `{ return p.a }` (ExprBodyDesugar,
        // which keeps the node and reads the same written-signature test),
        // so its value leaves the body exactly as that return's does
        // (_return, where dispatch_expr meets it).
        if n->body_kind == FnBodyKind::Expr
            && n->body_expr != &null
            && !n->is_noreturn
            && n->return_type != &null {
            self._ret_expr = n->body_expr
        }

        var saved    = self._enter_body()
        var saved_rs = self._reuse_site.copy()
        var saved_rr = self._reuse_read.copy()
        var saved_rd = move(self._reuse_decl)
        var saved_ib = self._inst_binders.copy()
        self._reuse_site.clear()
        self._reuse_read.clear()
        self._reuse_decl = []
        self._inst_binders.clear()
        self._declare_params(n)
        var *out = self._base_traverse_function_decl(n)

        self._exit(MOVE_ON_RETURN)
        self._record_out(n)
        self._settle_locals(n)
        self._body_refusal      = saved_br
        self._no_hand           = saved_nh
        self._body_panics       = saved_bp
        self._fn                = saved_fn
        self._caps              = saved_caps
        self._out               = saved_out
        self._out_hits          = saved_hits
        self._out_when          = saved_when
        self._out_pty           = saved_pty
        self._out_pany          = saved_pany
        self._exits             = saved_exits
        self._assigning         = saved_asg
        self._pending_has_label = saved_hl
        self._pending_label     = saved_label
        self._ret_expr          = saved_ret
        self._leave_body(saved)
        if self._reuse_site.size() > 0 {
            n->move_reuse_site.from_vec(const &self._reuse_site, self.sc->ctx)
            n->move_reuse_read.from_vec(const &self._reuse_read, self.sc->ctx)
        }

        if self._inst_binders.size() > 0 && n->body_block != &null {
            var scan = BinderWriteScan()
            scan.binders = self._inst_binders.copy()
            scan.dyn()->dispatch_stmt(n->body_block)
            if scan.sites.size() > 0 {
                n->binder_write_site.from_vec(const &scan.sites, self.sc->ctx)
                n->binder_write_of.from_vec(const &scan.of, self.sc->ctx)
            }
        }

        self._reuse_site   = saved_rs
        self._reuse_read   = saved_rr
        self._reuse_decl   = saved_rd
        self._inst_binders = saved_ib
        return out
    }

    /// The rows of `n`'s by-value parameters that C++ passes as `T&&`
    /// (LocalEnds::declare_param): a plain by-value parameter of a function
    /// whose signature is Kairo's to choose (fn_keeps_value_params), of a
    /// destructive type or of one an instance may make so. Every parameter
    /// starts as the caller's (ParamOwner::Caller), so a second check of
    /// the tree leaves no stale answer; _settle_locals writes the rows'.
    priv fn _declare_params(self, n: *FunctionDecl) {
        for var i: usize = 0; i < n->params.size(); ++i {
            if n->params[i] != &null {
                n->params[i]->owner = ParamOwner::Caller
            }
        }

        if !self.sc->opts.destructive_moves
            || n->body_kind != FnBodyKind::Block && n->body_kind != FnBodyKind::Expr {
            return
        }

        if fn_keeps_value_params(n) {
            return
        }

        var ctor = decl_is_ctor(n, self.sc->ctx)
        for var i: usize = 0; i < n->params.size(); ++i {
            var *p = n->params[i]
            if !param_is_plain_value(p) || p->unname {
                continue
            }

            // By value in C++: the callee's own object, destroyed as any
            // by-value parameter is.
            if AttrFacts::type_is_relocatable(p->type_) {
                continue
            }

            var dm = destructive_type(self.sc, p->type_)
            if dm == LifecycleTri::Yes {
                self._ends.declare_param(
                    p,
                    false,
                    !ctor && !n->is_constexpr() && !names_cxx_member_type(p->type_),
                )
            } else if dm == LifecycleTri::Unknown
                && type_may_be_destructive(p->type_)
                && value_param_rule(n, p) == 1 {
                self._ends.declare_param(p, true, false)
            }
        }
    }

    /// A body starts clean: the enclosing body's flow, handed back for
    /// _leave_body, and a fresh one in its place.
    prot fn _enter_body(self) -> BodyFlow {
        var saved = BodyFlow{}
        saved.st           = move(self._st)
        saved.loops        = move(self._loops)
        saved.blocks       = move(self._blocks)
        saved.tries        = move(self._tries)
        saved.locals       = move(self._block_locals)
        saved.ends         = move(self._ends)
        saved.leaves       = self._leaves
        saved.list_mark    = self._list_mark
        self._list_mark    = usize::MAX
        self._block_locals = []
        self._ends         = LocalEnds()
        self._st           = MoveState()
        self._loops        = []
        self._blocks       = []
        self._tries        = []
        self._bodies += 1
        return saved
    }

    /// ...and leaves nothing behind: `saved`, _enter_body's, back.
    prot fn _leave_body(self, saved: BodyFlow) {
        if !self._blocks.is_empty() {
            kairo::std::ice_fail("MoveCheck: a block frame outlived its body")
        }

        self._st           = move(saved.st)
        self._loops        = move(saved.loops)
        self._blocks       = move(saved.blocks)
        self._tries        = move(saved.tries)
        self._block_locals = move(saved.locals)
        self._ends         = move(saved.ends)
        self._leaves       = saved.leaves
        self._list_mark    = saved.list_mark
        self._bodies -= 1
    }

    /// The modes of the locals of the body whose walk ends here: a C++
    /// exception may leave it where the walk does not see unless it is
    /// `noexcept`: a function by FunctionDecl::no_unwind, a closure (`f`
    /// null) unless the build is -funwind (EmitIR's closure head).
    prot fn _settle_locals(self, f: *FunctionDecl?) {
        var may_unwind = if (f == &null) => (self.sc->opts.unwind_all) else => !f->no_unwind
        self._ends.settle(self.sc, may_unwind)
    }

    /// MoveCheck::_body_refusal of the function `n`.
    priv fn _fn_refusal(self, n: *FunctionDecl) -> string {
        if n->is_eval() || n->is_constexpr() {
            return "it is a local of an 'eval' or constexpr function"
        }

        if decl_is_ctor(n, self.sc->ctx) {
            return "it is a local of a constructor"
        }

        // The walk has no exit at an `await`: a frame destroyed while
        // suspended there would hold a local this walk calls moved.
        if n->is_async() {
            return "it is a local of an 'async' function"
        }

        return ""
    }
}
