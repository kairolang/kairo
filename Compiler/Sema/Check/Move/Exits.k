/// --- The Kairo Project ---------------------- Sema/Check/Move/Exits.k --- ///
///
///   MoveCheck, part: leaving a body. Storage the body does not own (`self`, an
///   `@inout` parameter, what a parameter points at, a `|*x|` capture inside
///   its closure) that is still moved-from at an exit is recorded on the
///   function (FunctionDecl::move_out), with the outcomes of the exits that
///   leave it so (MoveOut::when): `return true` / `return false` of a `bool`
///   function, `return null` / a return of a value that cannot be null of a
///   `T?` function, any other return, and a panic that leaves the body. A part
///   moved on the way to a panic is recorded with the panic's type when that is
///   known statically. Each exit also says what each parameter row is there
///   (LocalEnds).
///
///   \par Boundary
///     Called at every exit: Bodies.k (fallthrough), Returns.k, Stmts.k
///     (`return` with no value), Panics.k (a panic that leaves the body),
///     Closures.k. Reads `_st`, `_fn`, `_caps`, `_returning`; writes `_out*`,
///     `_exits`, `_leaves` and the parameter rows of `_ends`.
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

import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::Casting::{
    cast,
    isa,
}
import AST::Node::Declarations::{
    FunctionDecl,
    MOVE_ON_PANIC,
    MoveOut,
    MoveOutState,
    ParamDecl,
}
import Sema::Check::EffectPropagation::pset_add
import Sema::Check::Move::Args
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::State::{
    MoveKind,
    MovedPart,
}
import Token::TokenKind::TokenKind

extend MoveCheck {
    /// The body leaves here, by the outcome `kind` (a MOVE_ON_* bit, or
    /// several when the outcome is not known): what is moved-from in
    /// storage it does not own (_outlives) stays so for the caller.
    prot fn _exit(self, kind: u8) {
        self._exit_by(kind, &null)
    }

    /// _exit, by a panic of type `ty` when `kind` has MOVE_ON_PANIC
    /// (null: a type not known statically).
    prot fn _exit_by(self, kind: u8, ty: *Type?) {
        if self._st.dead {
            return
        }

        self._leaves += 1
        self._param_exits()
        self._exits += 1
        for var i: usize = 0; i < self._st.moved.size(); ++i {
            if !self._outlives(self._st.moved[i]) {
                continue
            }

            var at = usize::MAX
            for var k: usize = 0; k < self._out.size(); ++k {
                if self._out[k].d == self._st.moved[i].d
                    && self._out[k].path == self._st.moved[i].path {
                    at = k
                }
            }

            if at == usize::MAX {
                at = self._out.size()
                self._out.push(self._st.moved[i].copy())
                self._out_hits.push(1)
                self._out_when.push(kind)
                self._out_pty.push(Vector<*Type>())
                self._out_pany.push(0)
            } else {
                self._out_hits[at] += 1
                self._out_when[at] = self._out_when[at] | kind
            }

            if (kind & MOVE_ON_PANIC) != 0 {
                if ty == &null {
                    self._out_pany[at] = 1
                } else {
                    pset_add(&self._tu, &self._out_pty[at], ty)
                }
            }
        }
    }

    /// The body is left on the current path: what each parameter row is
    /// there. Moved out by a real transfer of the whole of it on every
    /// path, it needs nothing; anything else is an exit it is alive at
    /// (LocalEnds::alive_unmoved_at_exit), and one where something other
    /// than such a transfer may have moved it, wholly or a part, is one a
    /// guard cannot end it at either (LocalEnds::dirty_at_exit).
    priv fn _param_exits(self) {
        var ps = self._ends.params()
        for var i: usize = 0; i < ps.size(); ++i {
            var *d = ps[i]
            var moved = self._st.is_disarmed(d)
                && (self._ends.is_dep_param(d)
                    || d == self._returning
                    || self._st.index_of(d, "") != usize::MAX)
            if moved {
                continue
            }

            // Alive on some path here. A guard's flag tells the paths
            // apart only when each move that reaches the exit is one of
            // the row's own sites, which clear it: a mark of any other
            // kind, of a part, or with no site of the row may have left
            // the object moved-from with the flag still set.
            self._ends.alive_unmoved_at_exit(d)
            var touched = self._st.is_disarmed(d) && self._st.index_of(d, "") == usize::MAX
            for var k: usize = 0; k < self._st.moved.size(); ++k {
                var *mp = &self._st.moved[k]
                // a field left unset holds no object to move or destroy
                if mp->d != d || mp->kind == MoveKind::Unset {
                    continue
                }

                if mp->kind != MoveKind::Transfer
                    || mp->path.size() > 0
                    || !self._ends.is_site(d, mp->site) {
                    touched = true
                }
            }

            if touched {
                self._ends.dirty_at_exit(d)
            }
        }
    }

    /// `mp` is storage the body being walked does not own: a closure's
    /// by-pointer capture, the function's `self` (not a destructor's, which
    /// ends the object), an `@inout` or C++ `T&` parameter, or what any
    /// parameter points at.
    priv fn _outlives(self, const mp: MovedPart) -> bool {
        // The caller sees a move made only at some instances as none: the
        // pattern's record (move_out) is every instance's.
        if mp.kind == MoveKind::Instance {
            return false
        }

        for var i: usize = 0; i < self._caps.size(); ++i {
            if self._caps[i] == mp.d {
                return true
            }
        }

        if self._fn == &null || !isa<ParamDecl>(mp.d) {
            return false
        }

        var *pd  = cast<ParamDecl>(mp.d)
        var mine = false
        for var i: usize = 0; i < self._fn->params.size(); ++i {
            if self._fn->params[i] == pd {
                mine = true
            }
        }

        if !mine {
            return false
        }

        if pd->is_self {
            return self._fn->op_token.size() == 0
                || self._fn->op_token.get(0)->kind != TokenKind::KwFinally
        }

        if self._by_ref_param(pd) {
            return true
        }

        for var i: usize = 0; i < mp.segs.size(); ++i {
            if mp.segs[i] == &null {
                return true
            }
        }

        return false
    }

    /// Files `_out` on `n` (FunctionDecl::move_out), replacing what an
    /// earlier walk of the same node left.
    prot fn _record_out(self, n: *FunctionDecl) {
        var outs: [MoveOut]
        var path: [*Decl?]
        var ptys: [*Type]
        for var i: usize = 0; i < self._out.size(); ++i {
            var idx = usize::MAX
            for var q: usize = 0; q < n->params.size(); ++q {
                if n->params[q] == self._out[i].d {
                    idx = q
                }
            }

            if idx == usize::MAX {
                continue
            }

            var mo = MoveOut{}
            mo.param  = idx as u32
            mo.first  = path.size() as u32
            mo.count  = self._out[i].segs.size() as u32
            mo.always = self._out_hits[i] == self._exits
            mo.when   = self._out_when[i]
            mo.at     = self._out[i].at
            mo.pfirst = ptys.size() as u32
            mo.pcount = 0
            mo.cxx_at = self._out[i].cxx_at
            if (mo.when & MOVE_ON_PANIC) != 0 && self._out_pany[i] == 0 {
                for var k: usize = 0; k < self._out_pty[i].size(); ++k {
                    ptys.push(self._out_pty[i][k])
                }

                mo.pcount = self._out_pty[i].size() as u32
            }

            for var k: usize = 0; k < self._out[i].segs.size(); ++k {
                path.push(self._out[i].segs[k])
            }

            outs.push(mo)
        }

        n->move_out.from_vec(const &outs, self.sc->ctx)
        n->move_out_path.from_vec(const &path, self.sc->ctx)
        n->move_out_panic.from_vec(const &ptys, self.sc->ctx)
        n->move_out_state = MoveOutState::Body
    }
}
