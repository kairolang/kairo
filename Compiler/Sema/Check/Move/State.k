/// --- The Kairo Project ---------------------- Sema/Check/Move/State.k --- ///
///
///   MoveCheck's per-path state: what is moved-from on the path being walked
///   (MoveState), what made each mark (MoveKind, MovedPart), the transfers
///   waiting on a later read (PendingMove), a local holding a call's outcome
///   (CondLink), and the join of two paths (move_join).
///
///   \par Joins
///     At a join, moved on either path means moved, and a dead path contributes
///     nothing. A `var` declaration starts a new binding. A part is a field
///     path (`p.a.b`, `self.r`) or what a pointer on the path points at
///     (`p->r`, `*p`, `h.link->a`); the path helpers say when one part is
///     inside, overlaps or is touched by a read of another.
///
///   \par Limits
///     By name only: a second pointer to the same object does not see a move
///     made through the first. Path-insensitive by design: the right operand of
///     `&&` moves on one path only, so after `if a && f(x) { return }` x is
///     maybe-moved, and a read under `if !a` is reported. Proving it
///     unreachable would need the values of conditions, which this dataflow
///     does not track.
///
///   \par Boundary
///     Value types and free functions only: no MoveCheck state. Written by
///     Marks.k (marks), Pending.k (pending moves), Conds.k (links), Lifecycle.k
///     and Disarm.k (ended, disarmed, parts); joined by Flow.k, Conds.k and
///     Panics.k.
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
    Expr,
}
import AST::Node::Declarations::ParamDecl
import Location::SourceRange::SourceRange
import Support::Ascii::rfind_byte
import Support::NullAddr::unset_ptr

/// What made a MovedPart. Every kind is moved-from for use-after-move;
/// only a REAL transfer moved the object out, so only after one may a
/// provider skip the moved-from object's destructor (disarm_local_at,
/// Optimize/LocalDisposition.k). Every other kind may leave the object
/// owning its resource, and skipping its destructor would leak it.
pub enum MoveKind derives u8 {
    /// Real: a Kairo move construction (a variable, a field, a by-value
    /// parameter initialized from it), a move assignment, or a return of
    /// its value. The site is in move_sites and C++ moves the object.
    Transfer = 0,
    /// `x.finally()` ended the whole local (CallExpr::finalize): a read is
    /// SC303E, a second `finally()` SC304E, and an assignment does not
    /// revive it (MoveState::clear keeps it; the object is destroyed).
    Finalize,
    /// The whole local was declared with no initializer and a type with no
    /// default (VariableDecl::starts_empty): its storage holds no object
    /// until a whole assignment builds one. A use before that is SC179E.
    /// Like Finalize in every other way: MoveState::clear keeps it, and
    /// the assignment that builds the object takes it out (_remake).
    Unbuilt,
    /// A field of a local that its construction left unset: a record that
    /// declares no constructor, built by braces that leave the field out,
    /// by `R()` or by `var r: R`, where the field's type has no value to
    /// assume (Substitution::why_no_default_leaving_unset). The object is
    /// built; only this part holds no value. A read of the part, or of
    /// anything holding it, is SC179E (_unset_use); a store to it sets it
    /// (MoveState::clear).
    Unset,
    /// Not real: a C++ `T&&` parameter or a forwarding pack. The callee
    /// gets a reference and may never take the value.
    RefParam,
    /// Not real: a parameter no declaration names (a call through a
    /// function value, an unresolved or a C variadic callee), whose
    /// passing mode is not known.
    UnknownParam,
    /// Not real: a `@move` parameter, emitted as C++ `T&&`. The callee
    /// holds a reference to the caller's object, not the object.
    MoveParam,
    /// Not real: a function with no readable body, taken to move what it
    /// can reach (_call_unseen). It may as well have kept it in place.
    Unseen,
    /// Not real: a C++ body moves out of the object through a `T&` / `T*`
    /// (_call_cxx). The object stays in the caller's storage, moved-from,
    /// and C++ still destroys a moved-from object.
    CxxBody,
    /// Not real: a C++ call whose body could not be inspected, taken to
    /// move under -fstrict-cxx-moves. Nothing is known to have moved.
    CxxAssumed,
    /// Not real: a part a callee's record leaves moved-from
    /// (_call_leaves, FunctionDecl::move_out). The callee moved out of the
    /// caller's storage, which still holds the moved-from object.
    CalleeLeaves,
    /// Not real: moved into a closure by capture. The closure object owns
    /// the moved value, but the capture is built where the closure is, and
    /// a provider has to prove that closure is built on the path, once.
    Capture,
    /// Not real: what a closure's body leaves moved-from in storage it
    /// captured, applied where the closure is made, not where it runs.
    ClosureLeaves,
    /// A generic body's transfer out of storage it does not own (`*p`,
    /// `p->f`, `self.f`) of a value whose category the instance decides
    /// (_instance_move): a move at an instance that cannot copy the value, a
    /// copy at every other. A read of it is judged per instance
    /// (_reuse_site), never here.
    Instance,
}

/// `k` says the whole local's storage holds no object: ended by
/// `finally()`, or not built yet. A whole assignment there is a
/// construction, and anything else done to the local is an error.
pub fn move_kind_empty(k: MoveKind) -> bool {
    return k == MoveKind::Finalize || k == MoveKind::Unbuilt
}

/// One moved part: a binding, and the path under it that was moved out
/// ("" for the whole binding, "a.b" for `p.a.b`). A `*` segment is what a
/// pointer points at: "*.a" for `p->a`, "link.*" for `*h.link`.
pub class MovedPart {
    pub var d:     *Decl       = unset_ptr<Decl>()
    pub var path:  string      = ""
    pub var shown: string      = "" ///< the storage as source text: `p.a.b`, `p->a`, `*p`.
    pub var elem:  string      = "" ///< the element expression, when one was moved out of this storage.
    pub var at:    SourceRange ///< where it was moved.
    pub var how:   string      = "" ///< where it went, for the note.
    /// `path` step by step: the field per `.field`, null per pointer followed.
    pub var segs: [*Decl?]
    /// Moved by a call: where the callee's body moves it.
    pub var has_via:  bool        = false
    pub var via:      SourceRange
    pub var via_text: string      = "" ///< the note at `via`; empty for the callee's move.
    pub var kind:     MoveKind    = MoveKind::Transfer
    /// The moved expression, for a Transfer, RefParam or MoveParam; null
    /// for every other kind.
    pub var site: *Expr? = null
    /// Moved because -fstrict-cxx-moves took a C++ call it could not
    /// inspect to move it, here or in a callee (MoveOut::cxx_at): that
    /// call. Invalid otherwise.
    pub var cxx_at: SourceRange = SourceRange::invalid()
    /// The user's by-value parameter it was passed to, which could borrow
    /// instead; null for every other move.
    pub var into: *ParamDecl? = null
    /// An Unset part's field, for the note; null for every other kind.
    pub var field: *Decl? = null
    fn MovedPart(self) { }

    fn copy(const self) -> MovedPart {
        var r = MovedPart()
        r.d        = self.d
        r.path     = self.path.copy()
        r.shown    = self.shown.copy()
        r.elem     = self.elem.copy()
        r.at       = self.at
        r.how      = self.how.copy()
        r.segs     = self.segs.copy()
        r.has_via  = self.has_via
        r.via      = self.via
        r.via_text = self.via_text.copy()
        r.kind     = self.kind
        r.site     = self.site
        r.cxx_at   = self.cxx_at
        r.into     = self.into
        r.field    = self.field
        return r
    }
}

/// `d` is one of `declared[fresh..]`.
priv fn _declared_in(d: *Decl, const declared: [*Decl], fresh: usize) -> bool {
    for var i: usize = fresh; i < declared.size(); ++i {
        if declared[i] == d {
            return true
        }
    }

    return false
}

/// An independent copy of `v`.
pub fn copy_parts(const v: [MovedPart]) -> [MovedPart] {
    var out: [MovedPart]
    for var i: usize = 0; i < v.size(); ++i {
        out.push(v[i].copy())
    }

    return out
}

/// A transfer that moves only if nothing reads the binding again: a value
/// whose type is a generic parameter's (its category is the instance's,
/// ClassLifecycle Unknown), or an expansion `xs...` of a forwarding pack.
/// A later read of the binding on any path makes the site a copy (the
/// expression left as it is), and a site never read again moves.
pub class PendingMove {
    pub var d:       *Decl  = unset_ptr<Decl>()
    pub var path:    string = ""
    pub var site:    *Expr  = unset_ptr<Expr>()
    pub var is_pack: bool   = false             ///< site is a PackExpansionExpr.
    /// site is the left operand of a derived `op +` (MoveCheck::
    /// _derived_operand): a later read leaves it a copy the type cannot make.
    pub var is_derived: bool = false
    fn PendingMove(self) { }

    fn copy(const self) -> PendingMove {
        var r = PendingMove()
        r.d          = self.d
        r.path       = self.path.copy()
        r.site       = self.site
        r.is_pack    = self.is_pack
        r.is_derived = self.is_derived
        return r
    }
}

/// A match binder that is no copy: it names the value (or, under a record
/// pattern, the part `path` of it) that `scrut` names.
pub struct PlacedBinder {
    pub var scrut: *Expr? = null
    pub var path:  string = ""
}

extend PlacedBinder impl Copyable {
    pub fn copy(const self) -> PlacedBinder {
        return PlacedBinder { scrut: self.scrut, path: self.path.copy() }
    }
}

/// `inner` is `outer` or a part of it.
pub fn path_within(const inner: string, const outer: string) -> bool {
    if outer.size() == 0 || inner == outer {
        return true
    }

    return inner.starts_with(outer.copy() + ".")
}

/// `a` and `b` name overlapping storage: one is the other or a part of it.
pub fn path_overlaps(const a: string, const b: string) -> bool {
    return path_within(a, b) || path_within(b, a)
}

/// A read of `read` touches the moved part `moved`: it is that part or
/// inside it, or it holds the part by value. Storage that only points at
/// the part (`p`, with `p->a` moved) is read without touching it.
pub fn read_touches(const moved: string, const read: string) -> bool {
    if path_within(read, moved) {
        return true
    }

    if !path_within(moved, read) {
        return false
    }

    var star = rfind_byte(moved, ('*' as u8))
    return star == moved.size() || star < read.size()
}

/// `a` and `b` are the same range.
pub fn same_range(a: SourceRange, b: SourceRange) -> bool {
    return a.start == b.start && a.end == b.end
}

/// A local initialised from a call (`var ok = q.push(&t)`, `var r? =
/// find(&t)`): the parts the call marked moved-from on every outcome, which
/// were whole before it, and the outcomes on which its record moves each.
/// A test of the local as a condition splits them as a test of the call
/// would (MoveCheck::_link_cond). It holds only while the local keeps the
/// call's value and each part keeps the call's mark: any other use of the
/// local drops it (the local may be changed through it), as does an
/// assignment to it, another move of a part (MoveState::mark), and a join
/// whose other side does not hold the same link.
pub class CondLink {
    pub var d:     *Decl       = unset_ptr<Decl>() ///< the local.
    pub var site:  SourceRange ///< the call: the `at` of every mark it made.
    pub var nul:   bool        = false ///< a `T?` result, tested against null; a `bool` otherwise.
    pub var parts: [MovedPart]
    pub var when:  [u8]
    fn CondLink(self) { }

    fn copy(const self) -> CondLink {
        var r = CondLink()
        r.d     = self.d
        r.site  = self.site
        r.nul   = self.nul
        r.parts = copy_parts(self.parts)
        r.when  = self.when.copy()
        return r
    }

    fn holds(self, const d: *Decl, const path: string) -> bool {
        for var i: usize = 0; i < self.parts.size(); ++i {
            if self.parts[i].d == d && self.parts[i].path == path {
                return true
            }
        }

        return false
    }

    /// `o` is the same link: the same local, from the same call, over the
    /// same parts.
    fn same(const self, const o: CondLink) -> bool {
        if self.d != o.d
            || self.nul != o.nul
            || !same_range(self.site, o.site)
            || self.parts.size() != o.parts.size() {
            return false
        }

        for var i: usize = 0; i < self.parts.size(); ++i {
            if self.parts[i].d != o.parts[i].d || self.parts[i].path != o.parts[i].path {
                return false
            }
        }

        return true
    }
}

/// The moved-from set on one path. `dead` after return/break/continue/panic
/// or a call that does not return: the path has left the block and
/// contributes nothing to a join.
pub class MoveState {
    pub var moved: [MovedPart]
    pub var dead:  bool        = false
    /// Bindings already reported used-after-move on this path. One error per
    /// BINDING, not per read: three reads of one moved `e` in a loop are one
    /// mistake, and three errors for it is the cascade the poison rule exists
    /// to prevent. Travels with the flow state, so a reassignment (clear)
    /// re-arms it, a join unions it, and a loop's back edge carries it.
    pub var reported: [*Decl]
    /// Transfers still waiting to learn whether a read follows (PendingMove).
    pub var pend: [PendingMove]
    /// Locals whose value says which of a call's marks hold (CondLink).
    pub var links: [CondLink]
    /// Locals whose storage holds no object on EVERY path reaching here,
    /// ended by `finally()` or declared and not built yet: a join keeps
    /// only what both sides hold. The may-side is the MoveKind::Finalize
    /// and MoveKind::Unbuilt parts of `moved` (move_kind_empty).
    /// Independent of `links`: a link says which of a call's marks hold,
    /// an ended local has no value to test.
    pub var ended: [*Decl]
    /// Locals moved by a real transfer a provider may disarm
    /// (LocalEnds::moved_at) on EVERY path reaching here; joined like
    /// `ended`. A whole assignment or a declaration takes the local out.
    /// A site whose evaluation the walk cannot place on every path it
    /// stands on (MoveCheck::_no_must) is not added: the set may say less
    /// than the truth, never more.
    pub var disarmed: [*Decl]
    /// Parts moved by a real transfer that may be left out of their
    /// local's destruction (LocalEnds::part_moved_at) on EVERY path
    /// reaching here; joined like `disarmed`. An assignment to a part, or
    /// to what holds it, takes it out.
    pub var parts: [MovedPart]
    /// Locals that may hold a closure with a MOVE capture (one this walk
    /// saw built, or a copy of such a local): such a `fn` value cannot be
    /// copied. Joined by union: a copy on a path that holds one traps.
    pub var move_fns: [*Decl]
    /// Locals whose defaults may still be in place, of those
    /// SemaContext::dead_defaults lists: a whole assignment takes one out, a
    /// read of any part of it is SC484E. Joined by union.
    pub var dead_defaults: [*Decl]
    /// Fields of a local left unset only where a specialization serves the
    /// instance (MovedPart::site: the braces). Apart from `moved`, whose
    /// first part a read touches decides what it is: none of these hides
    /// another. Joined by union, dropped by a store as an Unset part is.
    pub var spec_unset: [MovedPart]
    fn MoveState(self) { }

    fn copy(const self) -> MoveState {
        var r = MoveState()
        r.moved    = copy_parts(self.moved)
        r.dead     = self.dead
        r.reported = self.reported.copy()
        for var i: usize = 0; i < self.pend.size(); ++i {
            r.pend.push(self.pend[i].copy())
        }

        for var i: usize = 0; i < self.links.size(); ++i {
            r.links.push(self.links[i].copy())
        }

        r.ended         = self.ended.copy()
        r.disarmed      = self.disarmed.copy()
        r.parts         = copy_parts(self.parts)
        r.move_fns      = self.move_fns.copy()
        r.dead_defaults = self.dead_defaults.copy()
        r.spec_unset    = copy_parts(self.spec_unset)

        return r
    }

    /// A live path on which nothing was moved, ended or is pending: every
    /// state of this kind is the same one.
    fn is_clear(const self) -> bool {
        return !self.dead
            && self.moved.is_empty()
            && self.reported.is_empty()
            && self.pend.is_empty()
            && self.links.is_empty()
            && self.ended.is_empty()
            && self.disarmed.is_empty()
            && self.parts.is_empty()
            && self.move_fns.is_empty()
            && self.dead_defaults.is_empty()
            && self.spec_unset.is_empty()
    }

    /// This state, a join of `from` with the exit of code walked from it,
    /// says what `from` does but for the locals that code declared
    /// (`declared[fresh..]`): walked again from here, each declaration
    /// forgets its local first, so the code does what it did. `pending`: a
    /// pending transfer out of such a local may be one more.
    fn adds_nothing(const self,
                    const from:     MoveState,
                    const declared: [*Decl],
                    fresh:          usize,
                    pending:        bool) -> bool {
        // The sets a join intersects only lose, the others only gain.
        if self.dead != from.dead
            || self.links.size() != from.links.size()
            || self.ended.size() != from.ended.size()
            || self.disarmed.size() != from.disarmed.size()
            || self.parts.size() != from.parts.size()
            || self.moved.size() < from.moved.size() {
            return false
        }

        for var i: usize = 0; i < self.moved.size(); ++i {
            if i >= from.moved.size() {
                if !_declared_in(self.moved[i].d, declared, fresh) {
                    return false
                }

                continue
            }

            // mark() puts an empty storage's mark in a move's place.
            if self.moved[i].d != from.moved[i].d
                || self.moved[i].path != from.moved[i].path
                || self.moved[i].kind != from.moved[i].kind {
                return false
            }
        }

        for var i: usize = from.reported.size(); i < self.reported.size(); ++i {
            if !_declared_in(self.reported[i], declared, fresh) {
                return false
            }
        }

        for var i: usize = from.move_fns.size(); i < self.move_fns.size(); ++i {
            if !_declared_in(self.move_fns[i], declared, fresh) {
                return false
            }
        }

        for var i: usize = from.dead_defaults.size(); i < self.dead_defaults.size(); ++i {
            if !_declared_in(self.dead_defaults[i], declared, fresh) {
                return false
            }
        }

        for var i: usize = from.spec_unset.size(); i < self.spec_unset.size(); ++i {
            if !_declared_in(self.spec_unset[i].d, declared, fresh) {
                return false
            }
        }

        for var i: usize = from.pend.size(); i < self.pend.size(); ++i {
            if !pending || !_declared_in(self.pend[i].d, declared, fresh) {
                return false
            }
        }

        return true
    }

    fn has_part(const self, d: *Decl?, const path: string) -> bool {
        for var i: usize = 0; i < self.parts.size(); ++i {
            if self.parts[i].d == d && self.parts[i].path == path {
                return true
            }
        }

        return false
    }

    fn link_of(self, d: *Decl) -> usize {
        for var i: usize = 0; i < self.links.size(); ++i {
            if self.links[i].d == d {
                return i
            }
        }

        return usize::MAX
    }

    fn drop_link(self, d: *Decl) {
        var i: usize = 0
        while i < self.links.size() {
            if self.links[i].d == d {
                self.links.remove(i)
                continue
            }

            i += 1
        }
    }

    fn is_disarmed(const self, d: *Decl?) -> bool {
        for var i: usize = 0; i < self.disarmed.size(); ++i {
            if self.disarmed[i] == d {
                return true
            }
        }

        return false
    }

    fn holds_move_fn(const self, d: *Decl?) -> bool {
        for var i: usize = 0; i < self.move_fns.size(); ++i {
            if self.move_fns[i] == d {
                return true
            }
        }

        return false
    }

    fn is_ended(const self, d: *Decl?) -> bool {
        for var i: usize = 0; i < self.ended.size(); ++i {
            if self.ended[i] == d {
                return true
            }
        }

        return false
    }

    /// The part of `d` that says its storage may hold no object
    /// (move_kind_empty), or usize(-1).
    fn empty_at(self, d: *Decl?) -> usize {
        for var i: usize = 0; i < self.moved.size(); ++i {
            if self.moved[i].d == d && move_kind_empty(self.moved[i].kind) {
                return i
            }
        }

        return usize::MAX
    }

    /// A declaration of `d`: a new binding, nothing of the last one left
    /// (a `finally()` of it, an unbuilt state and a link included: clear
    /// drops the link).
    fn forget(self, d: *Decl) {
        self.clear(d, "")
        var i: usize = 0
        while i < self.moved.size() {
            if self.moved[i].d == d {
                self.moved.remove(i)
                continue
            }

            i += 1
        }

        var k: usize = 0
        while k < self.ended.size() {
            if self.ended[k] == d {
                self.ended.remove(k)
                continue
            }

            k += 1
        }

        var m: usize = 0
        while m < self.disarmed.size() {
            if self.disarmed[m] == d {
                self.disarmed.remove(m)
                continue
            }

            m += 1
        }

        var q: usize = 0
        while q < self.parts.size() {
            if self.parts[q].d == d {
                self.parts.remove(q)
                continue
            }

            q += 1
        }
    }

    fn add_pending(self, const p: PendingMove) {
        for var i: usize = 0; i < self.pend.size(); ++i {
            if self.pend[i].site == p.site {
                return
            }
        }

        self.pend.push(p.copy())
    }

    fn was_reported(self, d: *Decl) -> bool {
        for var i: usize = 0; i < self.reported.size(); ++i {
            if self.reported[i] == d {
                return true
            }
        }

        return false
    }

    /// What `b` has reported is reported here too.
    fn add_reported(self, const b: MoveState) {
        for var i: usize = 0; i < b.reported.size(); ++i {
            if !self.was_reported(b.reported[i]) {
                self.reported.push(b.reported[i])
            }
        }
    }

    /// some part of `d`, or all of it, is moved from.
    fn holds_move(self, d: *Decl) -> bool {
        for var i: usize = 0; i < self.moved.size(); ++i {
            if self.moved[i].d == d {
                return true
            }
        }

        return false
    }

    fn index_of(self, d: *Decl?, const path: string) -> usize {
        for var i: usize = 0; i < self.moved.size(); ++i {
            if self.moved[i].d == d && self.moved[i].path == path {
                return i
            }
        }

        return usize::MAX
    }

    /// The first moved part a read of `path` under `d` touches.
    fn overlap_of(self, d: *Decl?, const path: string) -> usize {
        for var i: usize = 0; i < self.moved.size(); ++i {
            if self.moved[i].d == d && read_touches(self.moved[i].path, path) {
                return i
            }
        }

        return usize::MAX
    }

    /// The first part of `d` moved out (not finalized or unbuilt) that
    /// holds `path` and is not `path` itself: a store to `path` writes
    /// into that moved-from object, it does not make it whole.
    fn enclosing_of(self, d: *Decl?, const path: string) -> usize {
        for var i: usize = 0; i < self.moved.size(); ++i {
            if self.moved[i].d == d
                && self.moved[i].path != path
                && path_within(path, self.moved[i].path)
                && !move_kind_empty(self.moved[i].kind) {
                return i
            }
        }

        return usize::MAX
    }

    /// `p` joins the parts only a specialization leaves unset.
    fn mark_spec_unset(self, const p: MovedPart) {
        for var i: usize = 0; i < self.spec_unset.size(); ++i {
            if self.spec_unset[i].d == p.d
                && self.spec_unset[i].path == p.path
                && self.spec_unset[i].field == p.field
                && self.spec_unset[i].site == p.site {
                return
            }
        }

        self.spec_unset.push(p.copy())
    }

    /// First move wins: the note points at where it happened first. A
    /// second move of a part a link holds, from anywhere but the link's
    /// call, is one a test of the local cannot take back: the link goes.
    ///
    /// A mark saying the storage holds no object (move_kind_empty: ended
    /// by `finally()`, or not built yet) wins over a move of the whole
    /// local met on another path, whichever side of the join it is on: the
    /// storage may be empty there, which is what a whole assignment after
    /// it has to know (_remake builds there, after destroying what the
    /// `live` flag says is in it). A move's mark alone would make that
    /// assignment an `op =` on storage with no object.
    fn mark(self, const p: MovedPart) {
        var at = self.index_of(p.d, p.path)
        if at == usize::MAX {
            self.moved.push(p.copy())
            return
        }

        if move_kind_empty(p.kind) && !move_kind_empty(self.moved[at].kind) {
            self.moved.remove(at)
            self.moved.push(p.copy())
        }

        var i: usize = 0
        while i < self.links.size() {
            if self.links[i].holds(p.d, p.path) && !same_range(self.links[i].site, p.at) {
                self.links.remove(i)
                continue
            }

            i += 1
        }
    }

    /// An assignment to `path` under `d`: that storage, and every part
    /// of it, holds a live value again, and a later move-then-use of it is a
    /// NEW mistake that must be reported, so the binding's report is dropped
    /// along with the move.
    fn clear(self, d: *Decl, const path: string) {
        self.drop_link(d)
        if path.size() == 0 {
            for var f: usize = 0; f < self.move_fns.size(); ++f {
                if self.move_fns[f] == d {
                    self.move_fns.remove(f)
                    break
                }
            }

            for var f: usize = 0; f < self.dead_defaults.size(); ++f {
                if self.dead_defaults[f] == d {
                    self.dead_defaults.remove(f)
                    break
                }
            }

            var m: usize = 0
            while m < self.disarmed.size() {
                if self.disarmed[m] == d {
                    self.disarmed.remove(m)
                    continue
                }

                m += 1
            }
        }

        var q: usize = 0
        while q < self.parts.size() {
            if self.parts[q].d == d && path_within(self.parts[q].path, path) {
                self.parts.remove(q)
                continue
            }

            q += 1
        }

        for var r: usize = 0; r < self.reported.size(); ++r {
            if self.reported[r] == d {
                self.reported.remove(r)
                break
            }
        }

        // A finalized or unbuilt local stays so: the store runs on storage
        // with no object, and the read the caller reports after it names
        // that.
        var i: usize = 0
        while i < self.moved.size() {
            if self.moved[i].d == d
                && !move_kind_empty(self.moved[i].kind)
                && path_within(self.moved[i].path, path) {
                self.moved.remove(i)
                continue
            }

            i += 1
        }

        var u: usize = 0
        while u < self.spec_unset.size() {
            if self.spec_unset[u].d == d && path_within(self.spec_unset[u].path, path) {
                self.spec_unset.remove(u)
                continue
            }

            u += 1
        }

        // A pending transfer out of the old value is that value's last use:
        // the new one is not the storage it read.
        var k: usize = 0
        while k < self.pend.size() {
            if self.pend[k].d == d && path_within(self.pend[k].path, path) {
                self.pend.remove(k)
                continue
            }

            k += 1
        }
    }
}

/// Moved on either path means moved. A dead path defers to the live one.
pub fn move_join(const a: MoveState, const b: MoveState) -> MoveState {
    if a.dead {
        return b.copy()
    }

    if b.dead {
        return a.copy()
    }

    // A link holds after the join only when it holds on both sides.
    var out = a.copy()
    out.links.clear()
    for var i: usize = 0; i < a.links.size(); ++i {
        for var k: usize = 0; k < b.links.size(); ++k {
            if a.links[i].same(b.links[k]) {
                out.links.push(a.links[i].copy())
                break
            }
        }
    }

    for var i: usize = 0; i < b.moved.size(); ++i {
        out.mark(b.moved[i])
    }

    for var i: usize = 0; i < b.spec_unset.size(); ++i {
        out.mark_spec_unset(b.spec_unset[i])
    }

    // Reported on either path stays reported: re-reporting after the join
    // would be the second error for the mistake one branch already named.
    out.add_reported(b)

    // Pending on either path: a read after the join demotes it either way.
    for var i: usize = 0; i < b.pend.size(); ++i {
        out.add_pending(b.pend[i])
    }

    // Ended on every path only when ended on both.
    var both: [*Decl]
    for var i: usize = 0; i < a.ended.size(); ++i {
        if b.is_ended(a.ended[i]) {
            both.push(a.ended[i])
        }
    }

    out.ended = both
    var moved_both: [*Decl]
    for var i: usize = 0; i < a.disarmed.size(); ++i {
        if b.is_disarmed(a.disarmed[i]) {
            moved_both.push(a.disarmed[i])
        }
    }

    out.disarmed = moved_both
    var parts_both: [MovedPart]
    for var i: usize = 0; i < a.parts.size(); ++i {
        if b.has_part(a.parts[i].d, a.parts[i].path) {
            parts_both.push(a.parts[i].copy())
        }
    }

    out.parts = parts_both
    for var i: usize = 0; i < b.move_fns.size(); ++i {
        if !out.holds_move_fn(b.move_fns[i]) {
            out.move_fns.push(b.move_fns[i])
        }
    }

    for d in b.dead_defaults {
        if !(d in out.dead_defaults) {
            out.dead_defaults.push(d)
        }
    }

    return out
}

/// An independent copy of `v`.
pub fn copy_states(const v: [MoveState]) -> [MoveState] {
    var out: [MoveState]
    for var i: usize = 0; i < v.size(); ++i {
        out.push(v[i].copy())
    }

    return out
}
