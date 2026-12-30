/// --- The Kairo Project -------------------- Sema/Check/Move/Callees.k --- ///
///
///   MoveCheck, part: what a callee leaves moved-from. A call marks the same
///   part of its argument moved-from that its callee's record says
///   (FunctionDecl::move_out, Exits.k); a callee of this TU not walked yet is
///   walked first. Only the called declaration is consulted: a call through an
///   interface, a virtual method, a function pointer or a stored closure marks
///   nothing. A C++ function's body is read instead (_call_cxx): a MOVE
///   argument it moves out of through a `T&` / `T*` is moved-from, and one it
///   cannot be inspected for is an unchecked assumption (-fstrict-cxx-moves
///   decides which).
///
///   \par Boundary
///     Called by Calls.k. Walks a callee through Bodies.k; writes `_walked`
///     (through the hook) and `_depth`; returns CallMarks for the caller's
///     context to apply.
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
    decl_is_imported,
    decl_name,
}
import AST::ExprFacts::callee_binds_receiver
import AST::LangItems::LangAttrs
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::canon_has_const
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    FnBodyKind,
    FunctionDecl,
    InterfaceDecl,
    MoveOutState,
    ParamDecl,
}
import AST::Node::Expressions
import Location::SourceRange::SourceRange
import Sema::Check::ClassLifecycle::{
    LifecycleFacts,
    moves_on_pass,
}
import Sema::Check::Move::Args
import Sema::Check::Move::Copies
import Sema::Check::Move::Frames::CallMarks
import Sema::Check::Move::Marks
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Places
import Sema::Check::Move::Places::MovePlace
import Sema::Check::Move::State::{
    MoveKind,
    MovedPart,
}
import Sema::Foreign::ForeignInstantiate::{
    CXX_MOVE_DEPTH,
    CxxMoveKind,
    CxxMoveVerdict,
}
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

extend MoveCheck {
    /// `def`'s body is walked before the call that needs what it leaves
    /// moved-from. Only a body of this TU, and once per run: what an
    /// earlier run left on the node is not read. Another TU's function is
    /// walked by its own TU, which is finished unless the two import each
    /// other; a function already being walked (recursion) says nothing yet.
    priv fn _walk_callee(self, def: *FunctionDecl) {
        if def->body_kind == FnBodyKind::None
            || def->body_recovered
            || self._depth >= 64
            || self._walked.count(def as usize as u64) != 0
            || !self._tu.in_this_tu(def) {
            return
        }

        self._depth += 1
        self.dyn()->traverse_function_decl(def)
        self._depth -= 1
    }

    /// The call `n` is to `f`, a function declared in Kairo with no
    /// definition Kairo can read (implemented in C or C++). What cannot be
    /// read is taken at its worst: every argument the body could move out
    /// of is moved-from after the call: a non-const receiver, an `@inout`
    /// argument, what a pointer to non-const points at. The note at the
    /// declaration says how to state what the function does: `@move` when
    /// it takes the value, `const` when it only reads. A function imported
    /// from a header is C++'s to describe (a `T&` parameter borrows, a
    /// `T&&` moves), and an interface method is called through its
    /// conformers.
    priv fn _call_unseen(self,
                         n:        *Expressions::CallExpr,
                         f:        *FunctionDecl,
                         is_ctor:  bool,
                         const ps: [*ParamDecl],
                         const es: [*Expr]) {
        if f->clang_decl != &null && !f->is_implicit && !self._st.dead {
            // What a body that does not compile does to its arguments says nothing.
            if !self._cxx_copies(n, f, ps, es) && !is_ctor {
                self._call_cxx(n, f, ps, es)
            }
        }

        if f->clang_decl != &null || f->is_implicit || is_ctor || self._st.dead {
            return
        }

        if f->semantic_dc != &null {
            var *owner? = unwrap!(f->semantic_dc)->owner_decl()
            if owner != &null && isa<InterfaceDecl>(owner) {
                return
            }
        }

        if f->move_out_state == MoveOutState::None && self._tu.in_this_tu(f) {
            f->move_out_state = MoveOutState::Assumed
        }

        var name = self._tu.decl_name(f)
        var how  = f"by the call to '{name}', whose body cannot be read and is taken to move it"
        if f->is_method() && callee_binds_receiver(n->callee) {
            var const_self = false
            for var i: usize = 0; i < f->params.size(); ++i {
                if !is_null_addr(f->params[i]) && f->params[i]->is_self && f->params[i]->is_const {
                    const_self = true
                }
            }

            var pl = self._place(n->callee)
            if !const_self
                && pl.d != &null
                && pl.rest == 1
                && !pl.opaque
                && self._may_be_moved(self._tu.receiver_type(n->callee)) {
                self._mark_place(pl, n->range, how, f)
            }
        }

        for var a: usize = 0; a < ps.size(); ++a {
            var *p = ps[a]
            if p->is_self || p->is_const {
                continue
            }

            var by_ref        = self._by_ref_param(p)
            var ct:    *Type? = null
            if p->type_ != &null {
                ct = if (unwrap!(p->type_)->canonical != &null) => (unwrap!(p->type_)->canonical) else => p->type_
            }

            var *pt? = if (ct != &null) => (self._tu.pointee(ct)) else => &null
            if !by_ref && (pt == &null || canon_has_const(pt)) {
                continue
            }

            var *x? = self._tu.strip_parens(es[a])
            var *u? = dyn_cast_if_present<Expressions::UnaryOperatorExpr>(x)
            var addr = u != &null
                && !is_null_addr(u->operand)
                && u->fix == Expressions::UnaryOperatorExpr::Fix::Prefix
                && (u->is_mode_marker
                    || u->op_token.kind == TokenKind::OpAmp && u->resolved_op == &null)
            if addr {
                x = unwrap!(u)->operand
            }

            var pl = self._place(x)
            if pl.d == &null || !pl.whole {
                continue
            }

            // A pointer binding: what it points at, which an element that
            // holds the pointer does not contain.
            if !by_ref && !addr {
                if pl.elem {
                    continue
                }

                pl.through()
            }

            var *vt? = if (by_ref || addr) => (unwrap!(x)->type_) else => pt
            if !self._may_be_moved(vt) {
                continue
            }

            self._mark_place(pl, n->range, how, f)
        }
    }

    /// The call `n` is to `f`, a C or C++ function. A MOVE argument bound
    /// to a `T&` / `T*` to non-const, or a MOVE object a non-const method
    /// runs on, is moved-from after the call when the callee's body moves
    /// out of it (ForeignInstantiate::cxx_moves_out). One whose body cannot
    /// be inspected borrows, on an unchecked assumption the TU records
    /// (SemaContext::assume); -fstrict-cxx-moves takes it at its worst
    /// instead, unless what could not be inspected is the toolchain's own
    /// library (CxxMoveKind::Assumed), which borrows on an assumption under
    /// either. A pack parameter is not asked about; a pointer to non-const
    /// in a C `...` position is (its body reads it back as any type).
    priv fn _call_cxx(self,
                      n:        *Expressions::CallExpr,
                      f:        *FunctionDecl,
                      const ps: [*ParamDecl],
                      const es: [*Expr]) {
        if self.sc->foreign == &null {
            return
        }

        var name = self._tu.decl_name(f)
        if f->is_method() && callee_binds_receiver(n->callee) {
            var pl = self._place(n->callee)
            if pl.d != &null
                && pl.rest == 1
                && !pl.opaque
                && self._may_be_moved(self._tu.receiver_type(n->callee)) {
                self._cxx_verdict(n, f, name, pl, -1)
            }
        }

        for var a: usize = 0; a < ps.size(); ++a {
            var *p = ps[a]
            if p->is_self || p->is_pack {
                continue
            }

            var by_ref        = self._by_ref_param(p)
            var ct:    *Type? = null
            if p->type_ != &null {
                ct = if (unwrap!(p->type_)->canonical != &null) => (unwrap!(p->type_)->canonical) else => p->type_
            }

            var *pt? = if (ct != &null) => (self._tu.pointee(ct)) else => &null
            if !by_ref && pt == &null {
                continue
            }

            self._cxx_arg(
                n,
                f,
                name,
                es[a],
                by_ref,
                pt,
                MoveCheck::_clang_index(f, p) as i32,
            )
        }

        // A C `...` argument has no declared type: only a pointer to non-const
        // can reach what the body reads back as it likes (a value is a copy).
        if !f->ffi_c_variadic {
            return
        }

        for var a: usize = ps.size(); a < es.size(); ++a {
            var *t? = es[a]->type_
            if t != &null && unwrap!(t)->canonical != &null {
                t = unwrap!(t)->canonical
            }

            var *pt? = if (t != &null) => (self._tu.pointee(t)) else => &null
            if pt == &null || canon_has_const(pt) {
                continue
            }

            self._cxx_arg(
                n,
                f,
                name,
                es[a],
                false,
                pt,
                MoveCheck::_clang_index(f, null) as i32 + (a - ps.size()) as i32,
            )
        }
    }

    /// The argument `e` of the C++ call `n` to `f`, bound to clang parameter
    /// `idx` (a `...` argument: past the last) by reference (`by_ref`) or as a
    /// pointer to `pt`: what the call does to the place it names.
    priv fn _cxx_arg(self,
                     n:          *Expressions::CallExpr,
                     f:          *FunctionDecl,
                     const name: string,
                     e:          *Expr,
                     by_ref:     bool,
                     pt:         *Type?,
                     idx:        i32) {
        // `unsafe &h` for a C++ `T*` is the address of `h` as well.
        var *x? = self._tu.strip_parens(e)
        while x != &null && isa<Expressions::UnsafeExpr>(x) {
            x = self._tu.strip_parens(cast<Expressions::UnsafeExpr>(x)->operand)
        }

        var *u? = dyn_cast_if_present<Expressions::UnaryOperatorExpr>(x)
        var addr = u != &null
            && !is_null_addr(u->operand)
            && u->fix == Expressions::UnaryOperatorExpr::Fix::Prefix
            && (u->is_mode_marker
                || u->op_token.kind == TokenKind::OpAmp && u->resolved_op == &null)
        if addr {
            x = unwrap!(u)->operand
        }

        var pl = self._place(x)
        if pl.d == &null || !pl.whole {
            return
        }

        if !by_ref && !addr {
            if pl.elem {
                return
            }

            pl.through()
        }

        var *vt? = if (by_ref || addr) => (unwrap!(x)->type_) else => pt
        if !self._may_be_moved(vt) {
            return
        }

        self._cxx_verdict(n, f, name, pl, idx)
    }

    /// `p`'s place among the parameters of the C++ `f`, as clang counts
    /// them: the receiver is none; null is one past the last.
    priv static fn _clang_index(f: *FunctionDecl, p: *ParamDecl?) -> u32 {
        var idx: u32 = 0
        for var q: usize = 0; q < f->params.size(); ++q {
            if f->params[q] == p {
                break
            }

            if !is_null_addr(f->params[q]) && !f->params[q]->is_self {
                idx += 1
            }
        }

        return idx
    }

    /// SC182E at each argument of the C++ call `n` to `f` whose type cannot
    /// be copied and that `f`'s body copies out of a `const T&`
    /// (ForeignInstantiate::cxx_copies). Where the body does not tell,
    /// nothing is said here and the backend reports the copy if there is one.
    /// True when an argument was reported.
    priv fn _cxx_copies(self,
                        n:        *Expressions::CallExpr,
                        f:        *FunctionDecl,
                        const ps: [*ParamDecl],
                        const es: [*Expr]) -> bool {
        var said = false
        if self.sc->foreign == &null || self._in_typeof {
            return false
        }

        for var a: usize = 0; a < ps.size(); ++a {
            var *p         = ps[a]
            var *e         = es[a]
            var tf         = LifecycleFacts()
            var rd: *Decl? = null
            if p->is_self
                || e->is_poisoned()
                || self._uncopyable_facts(e->type_, &tf, &rd) == &null {
                continue
            }

            if rd == &null || decl_is_imported(rd) {
                continue
            }

            // A pack's arguments follow it one by one.
            var idx = MoveCheck::_clang_index(f, p)
            for var k: usize = 0; k < a; ++k {
                if ps[k] == p {
                    idx += 1
                }
            }

            var at = SourceRange::invalid()
            if !unwrap!(self.sc->foreign)->cxx_copies(
                f,
                n->cxx_spec,
                n->cxx_spec_set,
                idx,
                self._tu.as_value(e->type_),
                self.sc->ctx->fid as i64,
                &at,
            ) {
                continue
            }

            said |= self._no_copy(
                e,
                f"'{self._tu.decl_name(f)}' copies this argument in C++: a value passed by reference is borrowed, never moved, so the copy needs a copy constructor",
                cxx: at,
            )
        }

        return said
    }

    /// What the C++ call `n` to `f` does to `pl`, reached through clang
    /// parameter `idx` (-1 the receiver): moved-from, borrowed, or
    /// borrowed on an assumption.
    priv fn _cxx_verdict(self,
                         n:          *Expressions::CallExpr,
                         f:          *FunctionDecl,
                         const name: string,
                         const pl:   MovePlace,
                         idx:        i32) {
        var v = unwrap!(self.sc->foreign)->cxx_moves_out(
            f,
            n->cxx_spec,
            n->cxx_spec_set,
            idx,
        )

        if v.kind == CxxMoveKind::None {
            return
        }

        var mp = MovedPart()
        mp.d       = unwrap!(pl.d)
        mp.path    = pl.path.copy()
        mp.shown   = pl.shown.copy()
        mp.segs    = pl.segs.copy()
        mp.at      = n->range
        mp.has_via = true
        mp.via     = if (v.at.is_valid()) => (v.at) else => f->range
        if v.kind == CxxMoveKind::Moves {
            mp.how      = f"by the call to '{name}'"
            mp.via_text = f"'{v.in_name}' moves it here"
            if !v.in_top {
                mp.via_text += f", called from '{name}'"
            }

            if !v.at.is_valid() {
                mp.via_text = f"declared here; '{v.in_name}' moves it, in a header with no source this build can show"
            }

            mp.kind = MoveKind::CxxBody
            self._mark_part(mp)
            return
        }

        if v.kind == CxxMoveKind::Assumed {
            self.sc->assume(
                n->range,
                MoveCheck::_library_assumption(v, name, pl.shown),
            )

            return
        }

        var why = self._cxx_unknown(v)
        // A language flag: Lib/builtin and Lib/std keep the default
        // (Compiler/Spec/Driver.md, dialect flags and the library).
        if !self.sc->opts.strict_cxx_moves || self.sc->in_library() {
            self.sc->assume(
                n->range,
                f"'{name}' is assumed not to move out of '{pl.shown}': {why}",
            )

            return
        }

        mp.how = f"by the call to '{name}', whose body cannot be inspected and is taken to move it under -fstrict-cxx-moves"
        mp.via_text = f"not inspected: {why}; with -fno-strict-cxx-moves the call borrows it, on an unchecked assumption"
        mp.kind   = MoveKind::CxxAssumed
        mp.cxx_at = n->range
        self._mark_part(mp)
    }

    /// The assumption a call to `name` makes when what the walk could not
    /// read is library functions with no visible body (CxxMoveKind::
    /// Assumed): it borrows `shown`, under -fstrict-cxx-moves too.
    priv static fn _library_assumption(const v:     CxxMoveVerdict,
                                       const name:  string,
                                       const shown: string) -> string {
        var lib = if (v.why == 2) => ("a C library function")
                  else => "a C++ standard library function"
        if v.blocker_top {
            return f"'{name}' is {lib} whose body is not visible: assumed not to move out of '{shown}'"
        }

        return f"'{name}' passes '{shown}' to '{v.blocker}', {lib} whose body is not visible: assumed not to move out of it"
    }

    /// The note at a C++ call -fstrict-cxx-moves took to move its argument,
    /// when a caller of the function that made it reports the move.
    prot static fn _strict_cxx_note() -> string {
        return "this C++ call could not be inspected and is taken to move it under -fstrict-cxx-moves; with -fno-strict-cxx-moves it borrows, on an unchecked assumption"
    }

    /// Why cxx_moves_out could not decide, for the assumption and the note.
    priv fn _cxx_unknown(self, const v: CxxMoveVerdict) -> string {
        if v.why == 2 {
            return if (v.blocker_top) => ("it is virtual, so an override may run instead")
                   else => f"it passes it to '{v.blocker}', a virtual call"
        }

        if v.why == 3 {
            return f"'{v.in_name}' passes it to a call through a pointer"
        }

        if v.why == 4 {
            return f"the inspection stops {CXX_MOVE_DEPTH} calls deep, in '{v.in_name}'"
        }

        if v.why == 5 {
            return if (v.blocker_top) => ("its body does not compile for this argument")
                   else => f"it passes it to '{v.blocker}', whose body does not compile for this argument"
        }

        if v.why == 6 {
            return "the template instance it calls is not known"
        }

        if v.why == 7 {
            return if (v.blocker_top) => ("it reads a pointer to it from a C `...` argument")
                   else => f"it passes it to '{v.blocker}' through a C `...` argument"
        }

        return if (v.blocker_top) => ("its body is not visible")
               else => f"it passes it to '{v.blocker}', whose body is not visible"
    }

    /// A value of type `t` can be left moved-from: only a MOVE type can,
    /// since taking a COPY value out of its storage copies it.
    priv fn _may_be_moved(self, t: *Type?) -> bool {
        return t != &null && moves_on_pass(self.sc, t)
    }

    /// `pl` becomes moved-from at `at`, by a call to `f`, whose body
    /// cannot be read: the note at the declaration says how to state what
    /// it does.
    priv fn _mark_place(self,
                        const pl:  MovePlace,
                        at:        SourceRange,
                        const how: string,
                        f:         *FunctionDecl) {
        var mp = MovedPart()
        mp.d       = unwrap!(pl.d)
        mp.path    = pl.path.copy()
        mp.shown   = pl.shown.copy()
        mp.segs    = pl.segs.copy()
        mp.at      = at
        mp.how     = how.copy()
        mp.has_via = true
        mp.via     = f->range
        var mv = LangAttrs::at(LangAttrs::param_move())
        mp.via_text = f"declared here with no body: write the parameter as '{mv}' if the function takes the value, or 'const' (a pointer to const) if it only reads it"

        mp.kind = MoveKind::Unseen
        self._mark_part(mp)
    }

    /// The call `n` to `f`: each part `f` leaves moved-from
    /// (FunctionDecl::move_out) is that part of the argument it was reached
    /// through, returned with the outcomes on which it is moved-from for
    /// the caller to mark (_apply). `ps` / `es` are the parameters bound
    /// and their arguments (a C `...` function's extra arguments end `es`).
    /// An argument that names no place marks nothing.
    /// A function with no readable body marks its worst case here, on every
    /// outcome (_call_unseen).
    prot fn _call_leaves(self,
                         n:        *Expressions::CallExpr,
                         f:        *FunctionDecl,
                         is_ctor:  bool,
                         const ps: [*ParamDecl],
                         const es: [*Expr]) -> CallMarks {
        var        cm   = CallMarks{}
        var unsafe *def = f->definition()
        if def == &null || def->body_kind == FnBodyKind::None {
            if def == &null {
                self._call_unseen(n, f, is_ctor, ps, es)
            }

            return cm
        }

        self._walk_callee(unsafe (def as *FunctionDecl))
        // In this TU the list is this run's only once the walk has ended.
        if self._tu.in_this_tu(unsafe (def as *FunctionDecl))
            && self._walked.count(def as usize as u64) == 0 {
            return cm
        }

        if def->move_out_state != MoveOutState::Body || def->move_out.size() == 0 || self._st.dead {
            return cm
        }

        var bound = !is_ctor && f->is_method() && callee_binds_receiver(n->callee)
        var name = self._tu.decl_name(unsafe (def as *FunctionDecl?))
        for var k: usize = 0; k < def->move_out.size(); ++k {
            var mo   = def->move_out[k]
            var idx  = mo.param as usize
            var i    = mo.first as usize
            var j    = i + (mo.count as usize)
            var pl   = MovePlace()
            var have = false
            // `&x` for a pointer parameter: the pointee is `x` itself.
            var skip = false
            if idx < f->params.size()
                && !is_null_addr(f->params[idx])
                && j <= def->move_out_path.size() {
                var *fp = f->params[idx]
                if fp->is_self && bound {
                    pl   = self._place(n->callee)
                    have = pl.d != &null && pl.rest == 1 && !pl.opaque
                } else if !(fp->is_self && is_ctor) {
                    for var a: usize = 0; a < ps.size(); ++a {
                        if ps[a] != fp {
                            continue
                        }

                        var *x? = self._tu.strip_parens(es[a])
                        var *u? = dyn_cast_if_present<Expressions::UnaryOperatorExpr>(
                            x,
                        )

                        if u != &null
                            && !is_null_addr(u->operand)
                            && u->fix == Expressions::UnaryOperatorExpr::Fix::Prefix
                            && (u->is_mode_marker
                                || u->op_token.kind == TokenKind::OpAmp
                                    && u->resolved_op == &null) {
                            skip = !u->is_mode_marker
                            x    = u->operand
                        }

                        pl   = self._place(x)
                        have = pl.d != &null && pl.whole
                    }
                }
            }

            if have {
                for var s = i; s < j; ++s {
                    var *seg? = def->move_out_path[s]
                    if seg == &null {
                        if skip {
                            skip = false
                            continue
                        }

                        // Behind a pointer an element holds: the container
                        // only points at it.
                        if pl.elem {
                            have = false
                        }

                        pl.through()
                    } else {
                        pl.field(self._tu.decl_name(seg), seg)
                    }
                }
            }

            if have {
                var mp = MovedPart()
                mp.d       = unwrap!(pl.d)
                mp.path    = pl.path.copy()
                mp.shown   = pl.shown.copy()
                mp.segs    = pl.segs
                mp.at      = n->range
                mp.how     = f"by the call to '{name}'"
                mp.has_via = true
                mp.via     = mo.at
                mp.kind    = MoveKind::CalleeLeaves
                mp.cxx_at  = mo.cxx_at
                if mo.cxx_at.is_valid() {
                    mp.how = f"by the call to '{name}', which calls a C++ function that could not be inspected"
                    if mo.at == mo.cxx_at {
                        mp.via_text = MoveCheck::_strict_cxx_note()
                    }
                }

                var tys: [*Type]
                var pe           = (mo.pfirst as usize) + (mo.pcount as usize)
                for var s = mo.pfirst as usize; s < pe && s < def->move_out_panic.size(); ++s {
                    tys.push(def->move_out_panic[s])
                }

                cm.parts.push(mp)
                cm.when.push(mo.when)
                cm.ptys.push(tys)
            }
        }

        return cm
    }
}
