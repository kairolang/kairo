/// --- The Kairo Project ----------------------- Codegen/Plan/Friends.k --- ///
///
///   EmitPlan, part: friends and borrowed declarations. The hidden foreign
///   declarations another header names (_BORROWED), and a record's friends
///   (FileFriends): the other declarations of its file that reach its
///   non-public members.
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
ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "vector"
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::ASTSupport::FrozenList
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::DeclFacts
import AST::Kind::TypeKind::TypeKind
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    QualifiedType,
    RecordType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations
import AST::Node::Program::TopLevelKind
import AST::Node::Statements::DeclStmt
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    FunctionPointerType,
    NullableType,
    PointerType,
    TupleType,
}
import AST::VisibilityFacts::{
    default_visibility_of,
    is_operator_fn,
}
import Codegen::Plan::Admit
import Codegen::Plan::EmitPlan::{
    EmitPlan,
    ExtScope,
    FileFriends,
    PlanMode,
    PlanNeed,
    PlanTier,
    _borrowed,
    _hdr_cycle_path,
    _hdr_cycle_scc,
}
import Codegen::Plan::Layout
import Codegen::Plan::Order
import Codegen::Plan::Visitors::{
    GlobalInitReach,
    HoistedLocals,
}
import Codegen::Plan::Witness
import Codegen::Spell::Spell::{
    Speller,
    vis_none,
    vis_priv,
    vis_prot,
    vis_pub,
}
import Support::Ascii::{
    is_ident_char,
    string_less,
}
import Support::NullAddr::is_null_addr
import Support::StrongComponents::strong_components

extend EmitPlan {
    /// # Hidden decls another header names (_BORROWED)

    pub static fn clear_borrowed() {
        _borrowed.clear()
        _hdr_cycle_path.clear()
        _hdr_cycle_scc.clear()
    }

    /// # Header includes and include cycles

    /// The headers a Header plan's text includes, by header path, once each
    /// in entry order: the module of every foreign entry reached at Complete,
    /// or whose function is declared (only an inline or template body names
    /// a foreign function, and tier 2 leaves it to its own header).
    /// `part`: 0 all of them; 1 those the declarations need (an entry the
    /// declarations reach at Complete, or a function they name); 2 the rest,
    /// which only the bodies need.
    pub fn header_includes(self, part: u8) -> [string] {
        var out: [string]
        for var i: usize = 0; i < self.entries.size(); ++i {
            var *e = &self.entries[i]
            if e->own || e->tier == PlanTier::Instantiations {
                continue
            }

            var is_fn = e->tier == PlanTier::Functions
            if e->need != PlanNeed::Complete && !is_fn {
                continue
            }

            if part != 0 {
                var by_decl = if (is_fn) => (self.decl_reached(e->decl))
                              else => self.decl_complete(e->decl)
                if by_decl != (part == 1) {
                    continue
                }
            }

            var p   = self._spell.header_path(Speller::tu_of(e->decl))
            var dup = false
            for var j: usize = 0; j < out.size(); ++j {
                if out[j] == p {
                    dup = true
                    break
                }
            }

            if !dup {
                out.push(p)
            }
        }

        return out
    }

    /// The path of the TU's own header (`a/b.hh`), as an includer spells it.
    pub fn own_header_path(self) -> string {
        return self._spell.header_path(self._cg->tu)
    }

    /// The path of the declaration part of header `p` (`a/b.hh` ->
    /// `a/b.decl.hh`): what a header in an include cycle includes of the
    /// others in its cycle group.
    pub static fn decl_unit_path(const p: string) -> string {
        if p.ends_with(".hh") {
            return p.subslice(0, p.size() - 3) + ".decl.hh"
        }

        return p.copy() + ".decl.hh"
    }

    /// The line a plain header writes where its includes end; never left in
    /// a written header (EmitCXXHeader::guard_macros replaces it).
    pub static fn macro_guard_mark() -> string {
        return "#pragma kairo_macro_guard"
    }

    /// `p`'s cycle group (from 1), or 0 when no include cycle runs through
    /// it (note_header_cycles).
    pub static fn header_cycle(const p: string) -> u32 {
        for var i: usize = 0; i < _hdr_cycle_path.size(); ++i {
            if _hdr_cycle_path[i] == p {
                return _hdr_cycle_scc[i]
            }
        }

        return 0
    }

    /// # The deferred tail of a cycle header (kals' bridge modes)
    ///
    /// With `#line` directives a header in an include cycle stays one file
    /// of declarations, `X.hh`, so its lines keep their Kairo mapping; what
    /// needs every header of the cycle complete (tier 3 and the bodies) is
    /// its tail, `X.tail.hh`. The first header of the cycle a C++ TU enters
    /// is its root: after its own declarations it includes every other
    /// header of the cycle, then every tail. A header entered while the
    /// root is open writes its declarations only. Each header defines
    /// cycle_macro on entry, ahead of its includes, and every include of a
    /// header of its cycle is guarded by that macro: a layout header's
    /// `_Pragma("once")` follows its prelude include, so a header re-entered
    /// from its own prelude's includes would otherwise write its
    /// declarations a second time.

    /// The path of the tail of header `p` (`a/b.hh` -> `a/b.tail.hh`).
    pub static fn tail_unit_path(const p: string) -> string {
        if p.ends_with(".hh") {
            return p.subslice(0, p.size() - 3) + ".tail.hh"
        }

        return p.copy() + ".tail.hh"
    }

    /// The headers of cycle group `g`, in path order: the same list for
    /// every header of the group, whichever run wrote it.
    pub static fn cycle_members(g: u32) -> [string] {
        var out: [string]
        for var i: usize = 0; i < _hdr_cycle_path.size(); ++i {
            if _hdr_cycle_scc[i] != g {
                continue
            }

            var at = out.size()
            while at > 0 && string_less(_hdr_cycle_path[i], out[at - 1]) {
                at -= 1
            }

            out.insert(at as usize, _hdr_cycle_path[i].copy())
        }

        return out
    }

    /// Defined by header `p` on entry, before any include.
    pub static fn cycle_macro(const p: string) -> string {
        return "__KAIRO_HDR_" + EmitPlan::_macro_part(p)
    }

    /// Defined by header `p` when it is its cycle's root.
    pub static fn cycle_root_macro(const p: string) -> string {
        return "__KAIRO_HDR_ROOT_" + EmitPlan::_macro_part(p)
    }

    /// Defined by the first header of group `g` entered (named after the
    /// group's first header in path order).
    pub static fn cycle_open_macro(g: u32) -> string {
        var members = EmitPlan::cycle_members(g)
        if members.is_empty() {
            return "__KAIRO_HDR_CYCLE"
        }

        return "__KAIRO_HDR_CYCLE_" + EmitPlan::_macro_part(members[0])
    }

    /// Guards the definition of record `qual` (its qualified name, with a
    /// specialization's arguments) in every header of an include cycle
    /// that writes it, its own and each other one that defines it first
    /// (InterfaceEmitter::defines); with `ahead`, the destructive-move
    /// trait's specialization written ahead of the definitions instead.
    pub static fn cycle_def_macro(const qual: string, ahead: bool) -> string {
        var pre = if (ahead) => ("__KAIRO_DMA_") else => "__KAIRO_DEF_"
        return pre + EmitPlan::_macro_part(qual)
    }

    /// `p` as identifier characters: each other byte becomes `_xHH`, so two
    /// paths give two names.
    priv static fn _macro_part(const p: string) -> string {
        var hex = "0123456789ABCDEF"
        var out = ""
        for var i: usize = 0; i < p.size(); ++i {
            var c = p.data()[i]
            if is_ident_char(c) && c != ('_' as u8) {
                out.push(c)
                continue
            }

            var b = ((c) as u32)
            out += "_x"
            out.push(hex.data()[(b >> 4) as usize])
            out.push(hex.data()[(b & 15) as usize])
        }

        return out
    }

    /// Records which headers sit in an include cycle: `paths[i]` includes
    /// every `to[k]` with `from[k]` == i. A header is in a cycle when it
    /// reaches itself; two are in one group when each reaches the other.
    pub static fn note_header_cycles(paths: [const string;],
                                     from:  [const usize;],
                                     to:    [const string;]) {
        _hdr_cycle_path.clear()
        _hdr_cycle_scc.clear()
        var n                 = paths.size()
        var adj_at:   [usize]
        var adj:      [usize]
        var in_cycle: [u8]                   ///< header i includes itself, or shares its component.
        in_cycle.resize(n, 0 as u8)
        for var i: usize = 0; i < n; ++i {
            adj_at.push(adj.size())
            for var k: usize = 0; k < from.size(); ++k {
                for var j: usize = 0; from[k] == i && j < n; ++j {
                    if paths[j] == to[k] {
                        adj.push(j)
                        if j == i {
                            in_cycle[i] = 1
                        }
                    }
                }
            }
        }

        adj_at.push(adj.size())
        var comp = strong_components(adj_at, adj)
        for var i: usize = 0; i < n; ++i {
            if comp[i] != i {
                in_cycle[i]       = 1
                in_cycle[comp[i]] = 1
            }
        }

        // By component, named by its first header: numbered in path order.
        var group: [u32]
        group.resize(n, 0 as u32)
        var next: u32 = 0
        for var i: usize = 0; i < n; ++i {
            if in_cycle[i] == 0 {
                continue
            }

            if comp[i] == i {
                next += 1
                group[i] = next
            }

            _hdr_cycle_path.push(paths[i].copy())
            _hdr_cycle_scc.push(group[comp[i]])
        }
    }

    /// After run() of a Header plan: every foreign function or global it
    /// admitted that its home's header leaves out is recorded for that home
    /// (_BORROWED). True when one was new: the home's plan then walks one
    /// more body, which may name another file's hidden decl in turn, so the
    /// driver repeats over every header until nothing is added.
    pub fn note_borrowed(self) -> bool {
        var added = false
        if self._mode != PlanMode::Header {
            return added
        }

        for var i: usize = 0; i < self.entries.size(); ++i {
            var *e = &self.entries[i]
            if e->own
                || e->decl == &null
                || e->scope != &null
                || e->witness != &null
                || e->inst != &null
                || e->eval_item != &null {
                continue
            }

            if (!isa_and_present<Declarations::FunctionDecl>(e->decl))
                && (!isa_and_present<Declarations::VariableDecl>(e->decl)) {
                continue
            }

            if !self._hidden(e->decl) || EmitPlan::_is_borrowed(e->decl) {
                continue
            }

            _borrowed.push(unwrap!(e->decl))
            added = true
        }

        return added
    }

    static fn _is_borrowed(d: *Decl?) -> bool {
        var *r? = Speller::rep(d)
        for var i: usize = 0; i < _borrowed.size(); ++i {
            if _borrowed[i] == d || _borrowed[i] == r {
                return true
            }
        }

        return false
    }

    /// The TU has nothing to define: no entry of its own at any tier and no
    /// instantiation homed here. A property of the PLAN, not of the file's
    /// bytes: a file of comments or of `pub import` lines is as empty as a
    /// zero-byte one. An empty TU gets no C++, no clang run, no object and no
    /// header. True for a TU with no program; asked before run(), it is no
    /// verdict (a debug build ICEs).
    pub fn is_empty(self) -> bool {
        eval if !defined!(NDEBUG) {
            if !self._ran {
                kairo::std::ice_fail(
                    r"EmitPlan::is_empty before run(): not run is not empty",
                )
            }
        }

        return self._empty
    }

    /// Every extension scope written in `d`'s OWN file, for the definition's
    /// `friend struct` lines, in plan order. Usually one; `module Geo { extend
    /// Point {...} }` beside a file-scope `extend Point` is two scopes in two
    /// namespaces, and both are friends under invariant 18, and the set is still
    /// closed at the file.
    fn friend_scopes_of(self, d: *Decl, @inout out: [*ExtScope]) {
        var *c?   = self.layout_decl(d)
        var *key? = self._scope_key(d)
        for var i: usize = 0; i < self._scopes.size(); ++i {
            var *s = &self._scopes[i]
            if s->target == &null || s->key != key {
                continue
            }

            if Speller::fid_of(s->anchor) != Speller::fid_of(c) {
                continue
            }

            // In source order, not plan order: two TUs touch the scopes in the
            // order their own code does, and the record's text must not care.
            var at = out.size()
            while at > 0 && unwrap!(out[at - 1]->anchor)->range.start.id > unwrap!(s->anchor)->range.start.id {
                at -= 1
            }

            out.push(s)
            var k = out.size() - 1
            while k > at {
                (out)[k] = (out)[k - 1]
                k -= 1
            }

            (out)[at] = s
        }
    }

    /// # File friends

    /// The record has a member C++ will see non-public (Speller::cxx_access).
    /// A compiler-made one never counts: only the record's own members call
    /// it. A function of the record's declaration, so of its file.
    fn needs_friends(self, d_in: *Decl?) -> bool {
        var *d? = Speller::rep(d_in)
        if d == &null
            || !(isa<Declarations::ClassDecl>(d)
                || isa<Declarations::StructDecl>(d)
                || isa<Declarations::UnionDecl>(d)) {
            return false
        }

        var fields:  FrozenList<*Declarations::FieldDecl>
        var methods: FrozenList<*Declarations::FunctionDecl>
        if isa<Declarations::ClassDecl>(d) {
            // A `derives priv` / `prot` edge narrows the inherited names with
            // `private:` / `protected:` usings (InterfaceEmitter::_edge_narrowing),
            // which the file must still reach through d.
            var *cd = cast<Declarations::ClassDecl>(d)
            for var i: usize = 0; i < cd->derives_list.size(); ++i {
                var *e = cd->derives_list.get(i)
                if !is_null_addr(e)
                    && (e->visibility == vis_priv() || e->visibility == vis_prot()) {
                    return true
                }
            }
        }

        fields  = DeclFacts::decl_fields(d)
        methods = DeclFacts::decl_methods(d)

        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            if is_null_addr(f) || f->is_implicit {
                continue
            }

            if self._spell.cxx_access(f) != vis_pub() {
                return true
            }
        }

        for var i: usize = 0; i < methods.size(); ++i {
            var *m = methods[i]
            if is_null_addr(m) || m->is_implicit {
                continue
            }

            if self._spell.cxx_access(m) != vis_pub() || self._included_private(m) {
                return true
            }
        }

        var *dc? = Speller::dc_of(d)
        if dc == &null {
            return false
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *nd = *dc->dc_decls.get(i)
            if is_null_addr(nd) || nd->is_implicit {
                continue
            }

            if !self._is_type_decl(nd) && !isa<Declarations::TypeAliasDecl>(nd) {
                continue
            }

            if self._spell.cxx_access(nd) != vis_pub() || self._included_private(nd) {
                return true
            }
        }

        return false
    }

    /// `d` has no visibility written and is `priv` by default, so what C++
    /// includes (a header, a kcc `#include "x.k"` stream) writes it
    /// `private:` (InterfaceEmitter::_cxx_vis) though cxx_access, which is
    /// the module's own object's view, reads it public. The record's file
    /// must still reach it there: a `pub inline` or generic function of the
    /// file that calls it is compiled in the includer's TU.
    priv fn _included_private(self, d: *Decl?) -> bool {
        if self.mode() == PlanMode::Preamble || d == &null || d->is_implicit || is_operator_fn(d) {
            return false
        }

        if self._spell.cxx_vis(d) != vis_none() {
            return false
        }

        return default_visibility_of(d) == VisibilityKind::Private
    }

    /// Record `d`'s friends (FileFriends), from `d`'s file's declarations.
    /// Coarse on purpose: everything of the file that may name a member Kairo
    /// lets it name, whether it does or not, so no walk of any body (which
    /// another TU may not have lowered) decides the text.
    ///
    /// Left out, because C++ cannot befriend it from here, and so still unable
    /// to reach a private member in the C++ (ClangDiagAdapter makes the clang
    /// error a loud internal one): a function whose signature names a nested
    /// type, not declarable ahead of the record. A function in another
    /// namespace of the file (a `module` block's), or an `ffi "c"` or `-> !`
    /// one, is befriended by its qualified name after a declaration of its own
    /// (_ff_fn_kind); a generic friend's parameters are spelled under names of
    /// their own (Speller::rename_tparams), so they never redeclare the
    /// record's.
    fn file_friends(self, d_in: *Decl?, out: *FileFriends) {
        var *d? = Speller::rep(d_in)
        if !self.needs_friends(d) {
            return
        }

        out->needed = true
        var *tu? = Speller::tu_of(d)
        if tu == &null || tu->program == &null {
            return
        }

        var ns = self._spell.ns_segments(d)
        // Only d itself is left out: a nested d befriends its outermost
        // record too, since C++ gives an enclosing class no access to a nested
        // one's private members.
        var *mine? = d
        self._ff_dc(tu, d, mine, unsafe &ns, out)
        var walked:  [*Decl]
        var *hoisted         = HoistedLocals::of(tu, &walked)
        for var i: usize = 0; i < hoisted->size(); ++i {
            var *h? = Speller::rep((*hoisted)[i])
            if h == &null || h->is_poisoned() || h == mine {
                continue
            }

            if isa<Declarations::ClassDecl>(h)
                || isa<Declarations::StructDecl>(h)
                || isa<Declarations::UnionDecl>(h) {
                self._ff_record(h, out)
                continue
            }

            var *f? = dyn_cast<Declarations::FunctionDecl>(h)
            if f != &null {
                self._ff_add_fn(f, unsafe &ns, out)
            }
        }

        // The witnesses of what the file declares d implements: on d itself,
        // and on every `extend d impl I` of the file.
        var edges = DeclFacts::decl_implements(d)
        for var i: usize = 0; i < edges.size(); ++i {
            if !is_null_addr(edges.get(i)) {
                self._ff_iface(edges.get(i)->base, out, 0)
            }
        }

        var *items = &unwrap!(tu->program)->items
        for var i: usize = 0; i < items->size(); ++i {
            var item = *items->get(i)
            if item.kind == TopLevelKind::Stmt {
                var *ds? = dyn_cast<DeclStmt>(item.as_stmt())
                var *v? = if (ds != &null
                              && !is_null_addr(ds->decl)) => (dyn_cast<Declarations::VariableDecl>(
                              ds->decl,
                          ))
                          else => &null
                if v == &null || !GlobalInitReach::needs_thunk(&self._spell, v) {
                    continue
                }

                var vns = self._spell.ns_segments(v)
                if self._same_ns_vec(vns, ns) {
                    out->globals.push(v)
                }

                continue
            }

            if item.kind != TopLevelKind::Decl {
                continue
            }

            self._ff_ifaces_in(item.as_decl(), d, out)
        }
    }

    priv fn _ff_dc(self,
                   dc:   *DeclContext,
                   d:    *Decl?,
                   mine: *Decl?,
                   ns:   unsafe *[string],
                   out:  *FileFriends) {
        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *x = *dc->dc_decls.get(i)
            if !is_null_addr(x) {
                self._ff_decl(x, d, mine, ns, out)
            }
        }
    }

    priv fn _ff_decl(self,
                     x:    *Decl,
                     d:    *Decl?,
                     mine: *Decl?,
                     ns:   unsafe *[string],
                     out:  *FileFriends) {
        if x->is_poisoned() {
            return
        }

        if isa<Declarations::ModuleDecl>(x) {
            self._ff_dc(cast<Declarations::ModuleDecl>(x), d, mine, ns, out)

            return
        }

        if isa<Declarations::VisibilityGroupDecl>(x) {
            var *g = cast<Declarations::VisibilityGroupDecl>(x)
            for var i: usize = 0; i < g->members.size(); ++i {
                if !is_null_addr(g->members[i]) {
                    self._ff_decl(g->members[i], d, mine, ns, out)
                }
            }

            return
        }

        // An `ffi "c" { ... }` block is a group like a visibility one: its
        // members are top-level declarations stamped with the linkage.
        if isa<Declarations::FFIBlockDecl>(x) {
            var *g = cast<Declarations::FFIBlockDecl>(x)
            for var i: usize = 0; i < g->body.size(); ++i {
                if !is_null_addr(g->body[i]) {
                    self._ff_decl(g->body[i], d, mine, ns, out)
                }
            }

            return
        }

        if isa<Declarations::ExtensionDecl>(x) {
            var *e = cast<Declarations::ExtensionDecl>(x)
            if e->methods.size() == 0 || e->target == &null || unwrap!(e->target)->canonical == &null {
                return
            }

            // d's own scopes are friend_scopes_of's, qualified and admitted.
            var *c? = canon_unqual(unwrap!(e->target)->canonical)
            if isa_and_present<RecordType>(c)
                && self._scope_key(cast<RecordType>(unwrap!(c))->decl) == self._scope_key(
                    d,
                ) {
                return
            }

            // Unqualified, it names (or first declares) the struct in d's
            // namespace: the one place it can, with no prior declaration.
            var sns = self._spell.scope_ns(e)
            if !self._same_ns_vec(sns, *ns) {
                return
            }

            var nm = self._spell.ext_scope_name(e)
            for var i: usize = 0; i < out->scopes.size(); ++i {
                if self._spell.ext_scope_name(out->scopes[i]) == nm {
                    return
                }
            }

            out->scopes.push(e)
            return
        }

        if isa<Declarations::ClassDecl>(x)
            || isa<Declarations::StructDecl>(x)
            || isa<Declarations::UnionDecl>(x) {
            var *r? = Speller::rep(x)
            if r != x
                || r == mine
                || unwrap!(r)->is_implicit
                || Speller::is_record_spec(r)
                || DeclFacts::decl_only_forward(r) {
                return
            }

            if DeclFacts::decl_ffi_tag_target(r) != &null || !self._plannable(unwrap!(r)) {
                return
            }

            self._ff_record(r, out)
            return
        }

        var *f? = dyn_cast<Declarations::FunctionDecl>(x)
        if f == &null {
            return
        }

        var *rf = cast<Declarations::FunctionDecl>(unwrap!(Speller::rep(x)))
        if self._spell.is_main(rf) {
            if out->main == &null && Speller::c_linkage(rf).size() == 0 {
                out->main = rf
            }

            return
        }

        self._ff_add_fn(rf, ns, out)
    }

    priv fn _ff_add_fn(self,
                       f:   *Declarations::FunctionDecl,
                       ns:  unsafe *[string],
                       out: *FileFriends) {
        var k = self._ff_fn_kind(f, ns)
        if k == 0 {
            return
        }

        for var i: usize = 0; i < out->fns.size(); ++i {
            if out->fns[i] == f {
                return
            }
        }

        out->fns.push(f)
        out->far.push((k == 2) as u8)
    }

    priv fn _ff_record(self, r: *Decl?, out: *FileFriends) {
        for var i: usize = 0; i < out->records.size(); ++i {
            if out->records[i] == r {
                return
            }
        }

        out->records.push(unwrap!(r))
    }

    /// How `f` is befriended: 0 not at all; 1 unqualified, which names (or
    /// first declares) it in the record's namespace; 2 qualified, after an
    /// early declaration of its own (EmitPlan::friend_early): a function in
    /// another namespace of the file, or one whose first declaration must
    /// carry its `ffi "c"` linkage or `[[noreturn]]`, which a friend
    /// declaration may not.
    priv fn _ff_fn_kind(self, f: *Declarations::FunctionDecl, ns: unsafe *[string]) -> u8 {
        // A definition of a header's function, a C++ class's method too: the
        // header declares it, and every type it names, ahead of any record.
        // Not one returning a nested type: that may be private to the C++
        // class, and a friend line names it before the method's own scope.
        if Speller::defines_foreign(f) && !f->is_poisoned() {
            return if (Speller::foreign_gap(f).is_empty()
                       && !self._ff_nested(f->return_type, 0)) => 2
                   else => 0
        }

        // A specialization is befriended with its primary: a friend
        // template declaration names every specialization of it.
        if f->is_poisoned()
            || f->is_method()
            || DeclFacts::decl_extension_of(f) != &null
            || Speller::is_fn_spec(f) {
            return 0
        }

        if self._ff_nested(f->return_type, 0) || self._ff_nested(f->panic_result, 0) {
            return 0
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            var *pt? = (if (p->is_pack && p->pack_type != &null) => (p->pack_type) else => p->type_)
            if self._ff_nested(pt, 0) {
                return 0
            }
        }

        if f->is_noreturn || Speller::c_linkage(f).size() > 0 {
            return 2
        }

        var fns = self._spell.ns_segments(f)
        if !self._same_ns_vec(fns, *ns) {
            return 2
        }

        return 1
    }

    /// `t` names a record nested in another type: a name only a complete
    /// outer type declares, which the befriending record's definition may
    /// precede.
    priv fn _ff_nested(self, t: *Type?, depth: u32) -> bool {
        if t == &null || depth > 32 {
            return false
        }

        var *c? = if (t->canonical != &null) => (t->canonical) else => t
        match unwrap!(c)->kind {
            case TypeKind::QualifiedType {
                return self._ff_nested(cast<QualifiedType>(unwrap!(c))->inner, depth + 1)
            } case TypeKind::PointerType {
                return self._ff_nested(cast<PointerType>(unwrap!(c))->pointee, depth + 1)
            } case TypeKind::CXXLValueRefType {
                return self._ff_nested(
                    cast<CXXLValueRefType>(unwrap!(c))->referee,
                    depth + 1,
                )
            } case TypeKind::CXXRValueRefType {
                return self._ff_nested(
                    cast<CXXRValueRefType>(unwrap!(c))->referee,
                    depth + 1,
                )
            } case TypeKind::FixedArrayType {
                return self._ff_nested(
                    cast<FixedArrayType>(unwrap!(c))->element,
                    depth + 1,
                )
            } case TypeKind::NullableType {
                return self._ff_nested(cast<NullableType>(unwrap!(c))->inner, depth + 1)
            } case TypeKind::TupleType {
                var *tt = cast<TupleType>(unwrap!(c))
                for var i: usize = 0; i < tt->elements.size(); ++i {
                    if self._ff_nested(*tt->elements.get(i), depth + 1) {
                        return true
                    }
                }

                return false
            } case TypeKind::FunctionPointerType {
                var *ft = cast<FunctionPointerType>(unwrap!(c))
                if self._ff_nested(ft->return_type, depth + 1) {
                    return true
                }

                for var i: usize = 0; i < ft->params.size(); ++i {
                    if self._ff_nested(*ft->params.get(i), depth + 1) {
                        return true
                    }
                }

                return false
            } case TypeKind::RecordType {
                var *rt = cast<RecordType>(unwrap!(c))
                if rt->outer != &null {
                    return true
                }

                if rt->decl != &null && !DeclFacts::decl_is_imported(rt->decl) {
                    var *dc? = unwrap!(Speller::rep(rt->decl))->semantic_dc
                    if dc != &null
                        && dc->is_type_scope()
                        && dc->dc_kind != DeclContextKind::Extension {
                        return true
                    }
                }

                for var i: usize = 0; i < rt->args.size(); ++i {
                    if self._ff_nested(*rt->args.get(i), depth + 1) {
                        return true
                    }
                }

                return false
            } default {
                return false
            }
        }
    }

    /// Interface `t`'s decl and everything it derives, once each.
    priv fn _ff_iface(self, t: *Type?, out: *FileFriends, depth: u32) {
        if t == &null || t->canonical == &null || depth > 32 {
            return
        }

        var *c? = canon_unqual(t->canonical)
        if !isa_and_present<RecordType>(c) {
            return
        }

        var *id? = dyn_cast_if_present<Declarations::InterfaceDecl>(
            Speller::rep(
                DeclFacts::decl_pattern(Speller::rep(cast<RecordType>(unwrap!(c))->decl)),
            ),
        )

        if id == &null {
            return
        }

        var idd: *Decl = id
        for var i: usize = 0; i < out->ifaces.size(); ++i {
            if out->ifaces[i] == idd {
                return
            }
        }

        out->ifaces.push(idd)
        for var i: usize = 0; i < id->derives_list.size(); ++i {
            var *e = id->derives_list.get(i)
            if !is_null_addr(e) {
                self._ff_iface(e->base, out, depth + 1)
            }
        }
    }

    priv fn _ff_ifaces_in(self, cand: *Decl?, d: *Decl?, out: *FileFriends) {
        if cand == &null {
            return
        }

        if isa<Declarations::VisibilityGroupDecl>(cand) {
            var *g = cast<Declarations::VisibilityGroupDecl>(cand)
            for var i: usize = 0; i < g->members.size(); ++i {
                self._ff_ifaces_in(g->members[i], d, out)
            }

            return
        }

        if isa<Declarations::FFIBlockDecl>(cand) {
            var *g = cast<Declarations::FFIBlockDecl>(cand)
            for var i: usize = 0; i < g->body.size(); ++i {
                self._ff_ifaces_in(g->body[i], d, out)
            }

            return
        }

        if isa<Declarations::ModuleDecl>(cand) {
            var *dc = cast<Declarations::ModuleDecl>(cand)
            for var i: usize = 0; i < dc->dc_decls.size(); ++i {
                self._ff_ifaces_in(*dc->dc_decls.get(i), d, out)
            }

            return
        }

        var *x? = dyn_cast<Declarations::ExtensionDecl>(cand)
        if x == &null || x->implements.size() == 0 {
            return
        }

        if self._ext_target(x) != self.layout_decl(d) {
            return
        }

        for var i: usize = 0; i < x->implements.size(); ++i {
            var *e = x->implements.get(i)
            if !is_null_addr(e) {
                self._ff_iface(e->base, out, 0)
            }
        }
    }

    /// Where record `d` is Complete, everything its friend lines name is
    /// declared ahead of it: each record (tier 0), each function's signature
    /// types (as its own declaration would need them; the function itself
    /// need not be), each witness primary, and `main` at global scope.
    fn _admit_friends(self, d: *Decl?) {
        var ff = FileFriends()
        self.file_friends(d, &ff)
        if !ff.needed {
            return
        }

        for var i: usize = 0; i < ff.records.size(); ++i {
            self._admit(ff.records[i], PlanNeed::Fwd)
        }

        for var i: usize = 0; i < ff.fns.size(); ++i {
            var *f = ff.fns[i]
            if ff.far[i] != 0 {
                var have = false
                for var k: usize = 0; k < self.friend_early.size(); ++k {
                    if self.friend_early[k] == f {
                        have = true
                        break
                    }
                }

                if !have {
                    self.friend_early.push(f)
                }
            }

            self._witness_bounds(f)
            for var j: usize = 0; j < f->params.size(); ++j {
                var *p = f->params[j]
                if is_null_addr(p) || p->is_self {
                    continue
                }

                self._admit_type(
                    (if (p->is_pack && p->pack_type != &null) => (p->pack_type) else => p->type_),
                    PlanNeed::Fwd,
                )
            }

            self._admit_type(f->return_type, PlanNeed::Fwd)
            self._admit_type(f->panic_result, PlanNeed::Fwd)
            self._admit_type(f->panic_gen, PlanNeed::Fwd)
        }

        for var i: usize = 0; i < ff.ifaces.size(); ++i {
            self._witness_primary(ff.ifaces[i])
        }

        for var i: usize = 0; i < ff.globals.size(); ++i {
            self._admit_type(ff.globals[i]->type_, PlanNeed::Fwd)
        }

        if ff.main != &null {
            self.main_friend = ff.main
            for var j: usize = 0; j < unwrap!(ff.main)->params.size(); ++j {
                var *p = unwrap!(ff.main)->params[j]
                if !is_null_addr(p) && !p->is_self {
                    self._admit_type(p->type_, PlanNeed::Fwd)
                }
            }
        }
    }
}
