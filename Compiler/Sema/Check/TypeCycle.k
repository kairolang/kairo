/// --- The Kairo Project ----------------------- Sema/Check/TypeCycle.k --- ///
///
/// Reject types whose definition requires their own layout.
///
///   \detail
///     DFS with a three-colour map over by-value edges only: value
///     members, bases, fixed-array elements, and template arguments that
///     land by value. Pointer and reference edges are excluded, they are
///     satisfied by a forward declaration. Grey-on-grey is the cycle; the
///     DFS stack is the diagnostic path. MUST run before anything that
///     asks for a layout or a size: those walks assume acyclicity and do
///     not terminate without it.
///
///     The colour map is two vectors rather than a hash: grey IS the DFS
///     stack (it has to be, the stack is the diagnostic), and black is an
///     append-only set. Both are scanned linearly; the type count per TU
///     is small and the alternative buys nothing measurable.
///
///     A generic argument is a by-value edge only when the parameter it
///     binds is itself reached by value inside the record's own layout.
///     `Box<Node>` closes a cycle when `Box` stores its `T`; `Ptr<Node>`
///     does not when it only points at one. `_param_by_value` answers that
///     by walking the record's layout spine looking for the parameter, so
///     the edge set stays exactly "what contributes to size".
///
///     Every decl on a reported cycle is marked reported, so one cycle
///     produces one error no matter which of its members the outer walk
///     happened to enter it through.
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
import AST::DeclFacts::{
    dc_of,
    decl_name_tok,
    decl_pattern,
}
import AST::Kind::DeclKind::DeclKind
import AST::Kind::TypeKind::TypeKind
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
    isa,
}
import AST::Node::Declarations::{
    ClassDecl,
    EnumDecl,
    FieldDecl,
    InheritEdge,
    StorageClass,
    StructDecl,
    UnionDecl,
}
import AST::Node::Program::TopLevelKind
import AST::Node::Types::{
    FixedArrayType,
    GenericParamType,
    NullableType,
}
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Support::NullAddr::is_null_addr

pub class TypeCycleCheck {
    pub var sc: *SemaContext

    /// The DFS stack: the grey set, in path order.
    priv var _stack: [*Decl]

    /// `_site[i]` is the by-value edge inside `_stack[i]` that the walk
    /// descended through. One entry per stack entry, pushed together.
    priv var _site: [SourceRange]

    /// Fully explored, acyclic. Never revisited.
    priv var _black: [*Decl]

    /// Decls already named on a reported cycle.
    priv var _reported: [*Decl]

    fn TypeCycleCheck(self, sc: *SemaContext) {
        self.sc = sc
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::TypesResolved)
        var *tu? = self.sc->tu
        if tu == &null {
            return
        }

        if tu->program == &null {
            return
        }

        var *items = &unwrap!(tu->program)->items
        for var i: usize = 0; i < items->size(); ++i {
            var item = *items->get(i)
            if item.kind == TopLevelKind::Decl {
                self._walk_decl(item.as_decl())
            }
        }
    }

    /// # The outer walk: find every record, root a DFS at it

    priv fn _walk_decl(self, d: *Decl?) {
        if d == &null {
            return
        }

        if self._is_record(d) {
            self._visit(d, d->range, SourceLocation::invalid())
        }

        var *dc? = dc_of(d)
        if dc == &null {
            return
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            self._walk_decl(*dc->dc_decls.get(i))
        }
    }

    priv fn _is_record(self, d: *Decl) -> bool {
        return d->kind == DeclKind::ClassDecl
            || d->kind == DeclKind::StructDecl
            || d->kind == DeclKind::UnionDecl
            || d->kind == DeclKind::EnumDecl
    }

    /// # The DFS

    /// Descend into `d`, having arrived through the by-value edge written
    /// at `site`. Grey-on-grey is the cycle; `fix_at` is that edge's
    /// pointer fix-it, see `_type_edges`.
    priv fn _visit(self, d: *Decl?, site: SourceRange, fix_at: SourceLocation) {
        if d == &null {
            return
        }

        if !self._is_record(d) {
            return
        }

        if d->is_poisoned() {
            return
        }

        if self._index_of(self._black, d) != usize::MAX {
            return
        }

        var grey = self._index_of(self._stack, d)
        if grey != usize::MAX {
            self._report(grey, site, fix_at)
            return
        }

        self._stack.push(d)
        self._site.push(site)

        self._edges(d)

        self._stack.pop()
        self._site.pop()
        self._black.push(d)
    }

    /// Every by-value edge out of one record.
    priv fn _edges(self, d: *Decl) {
        match d->kind {
            case DeclKind::ClassDecl {
                var *n = cast<ClassDecl>(d)
                self._base_edges(&n->derives_list)
                self._field_edges(&n->fields)
            } case DeclKind::StructDecl {
                var *n = cast<StructDecl>(d)
                self._field_edges(&n->fields)
            } case DeclKind::UnionDecl {
                var *n = cast<UnionDecl>(d)
                self._field_edges(&n->fields)
            } case DeclKind::EnumDecl {
                // Only an ADT has layout of its own beyond the discriminant;
                // `underlying` is always a builtin.
                var *n = cast<EnumDecl>(d)
                for var i: usize = 0; i < n->variants.size(); ++i {
                    var *v = *n->variants.get(i)
                    if is_null_addr(v) {
                        continue
                    }

                    self._field_edges(&v->payload)
                }
            } default { }
        }
    }

    /// A base class contributes its whole layout; an interface does not, so
    /// only `derives_list` reaches here.
    priv fn _base_edges(self, bases: *FrozenList<InheritEdge>) {
        for var i: usize = 0; i < bases->size(); ++i {
            var *e = bases->get(i)
            if is_null_addr(e) {
                continue
            }

            self._type_edges(e->base, e->range, SourceLocation::invalid())
        }
    }

    priv fn _field_edges(self, fields: *FrozenList<*FieldDecl>) {
        for var i: usize = 0; i < fields->size(); ++i {
            var *f = *fields->get(i)
            if is_null_addr(f) {
                continue
            }

            // static/eval storage lives outside the object.
            if f->storage == StorageClass::Static {
                continue
            }

            if f->storage == StorageClass::Eval {
                continue
            }

            // A field typed exactly the record gets the pointer fix-it; a
            // record buried in an array, a nullable or a generic argument
            // does not.
            var fix_at = SourceLocation::invalid()
            if f->type_ != &null {
                var *fc? = canon_unqual(unwrap!(f->type_)->canonical)
                if fc != &null && isa<RecordType>(fc) {
                    fix_at = unwrap!(f->type_)->range.start
                }
            }

            self._type_edges(f->type_, f->range, fix_at)
        }
    }

    /// Follow `t` down its by-value spine, visiting every record it puts
    /// inside the object being laid out. `fix_at` is where the pointer
    /// fix-it goes (`unsafe *` for SC227E, `*` for SC002E): the start of a
    /// field's type when that type is the record itself, else invalid (no
    /// fix-it). It belongs to this edge only: the edges of a record reached
    /// through it carry their own.
    priv fn _type_edges(self, t: *Type?, site: SourceRange, fix_at: SourceLocation) {
        if t == &null {
            return
        }

        var *c? = t->canonical
        if c == &null {
            c = t
        }

        match c->kind {
            case TypeKind::RecordType {
                var *r = cast<RecordType>(c)
                // The same by-value edge that would close a cycle needs the
                // held record's layout: a forward declaration never defined
                // has none to give (C++ "field has incomplete type").
                if self.sc->only_forward(r->decl) {
                    self._report_incomplete(unwrap!(r->decl), site, fix_at)
                    return
                }

                self._visit(r->decl, site, fix_at)
                // Which arguments the record stores by value is a question
                // for the PATTERN: an instance shell has no fields until M2
                // fills it, and would answer "none" for every `(i32, Arr)`.
                var *pat? = decl_pattern(r->decl)
                for var i: usize = 0; i < r->args.size(); ++i {
                    if self._param_by_value(pat, i, 0) {
                        self._type_edges(
                            *r->args.get(i),
                            site,
                            SourceLocation::invalid(),
                        )
                    }
                }
            } case TypeKind::FixedArrayType {
                self._type_edges(
                    cast<FixedArrayType>(c)->element,
                    site,
                    SourceLocation::invalid(),
                )
            } case TypeKind::NullableType {
                // `T?` holds its T in place (Compiler/Spec/Nullables.md#the-library-type: tagged, and a
                // niche is the T itself), so `class Node { var next: Node? }`
                // is a by-value loop like `var next: Node`.
                self._type_edges(
                    cast<NullableType>(c)->inner,
                    site,
                    SourceLocation::invalid(),
                )
            } case TypeKind::QualifiedType {
                // A const field is still by value.
                self._type_edges(cast<QualifiedType>(c)->inner, site, fix_at)
            } case TypeKind::SelfType {
                // `var x: Self` inside a record is that record by value.
                if self._stack.size() > 0 {
                    self._visit(
                        self._stack[self._stack.size() - 1],
                        site,
                        fix_at,
                    )
                }
            } default {
                // Pointer, nullable, vector, map, set, function pointer,
                // builtin, generic param: all satisfied by a forward
                // declaration, none contribute a size that recurses.
            }
        }
    }

    /// # Generic arguments

    /// True when `index`'s generic parameter of `rec` is reached by value
    /// somewhere in `rec`'s own layout, i.e. binding it to a type puts that
    /// type inside the object. Depth-capped rather than colour-mapped: the
    /// walk is over a record's fields, and a genuinely recursive one is what
    /// the outer DFS is here to report.
    priv fn _param_by_value(self, rec: *Decl?, index: usize, depth: u32) -> bool {
        if rec == &null {
            return false
        }

        if depth > 8 { // give up conservatively: assume by value
            return true
        }

        match rec->kind {
            case DeclKind::ClassDecl {
                var *n = cast<ClassDecl>(rec)
                if self._bases_use_param(&n->derives_list, rec, index, depth) {
                    return true
                }

                return self._fields_use_param(&n->fields, rec, index, depth)
            } case DeclKind::StructDecl {
                return self._fields_use_param(
                    &cast<StructDecl>(rec)->fields,
                    rec,
                    index,
                    depth,
                )
            } case DeclKind::UnionDecl {
                return self._fields_use_param(
                    &cast<UnionDecl>(rec)->fields,
                    rec,
                    index,
                    depth,
                )
            } case DeclKind::EnumDecl {
                var *n = cast<EnumDecl>(rec)
                for var i: usize = 0; i < n->variants.size(); ++i {
                    var *v = *n->variants.get(i)
                    if is_null_addr(v) {
                        continue
                    }

                    if self._fields_use_param(&v->payload, rec, index, depth) {
                        return true
                    }
                }

                return false
            } default {
                return false
            }
        }
    }

    priv fn _bases_use_param(self,
                             bases: *FrozenList<InheritEdge>,
                             rec:   *Decl,
                             index: usize,
                             depth: u32) -> bool {
        for var i: usize = 0; i < bases->size(); ++i {
            var *e = bases->get(i)
            if is_null_addr(e) {
                continue
            }

            if self._type_uses_param(e->base, rec, index, depth) {
                return true
            }
        }

        return false
    }

    priv fn _fields_use_param(self,
                              fields: *FrozenList<*FieldDecl>,
                              rec:    *Decl,
                              index:  usize,
                              depth:  u32) -> bool {
        for var i: usize = 0; i < fields->size(); ++i {
            var *f = *fields->get(i)
            if is_null_addr(f) {
                continue
            }

            if f->storage == StorageClass::Static {
                continue
            }

            if f->storage == StorageClass::Eval {
                continue
            }

            if self._type_uses_param(f->type_, rec, index, depth) {
                return true
            }
        }

        return false
    }

    /// The by-value spine again, but looking for one generic parameter
    /// rather than collecting records.
    priv fn _type_uses_param(self, t: *Type?, rec: *Decl, index: usize, depth: u32) -> bool {
        if t == &null {
            return false
        }

        var *c? = t->canonical
        if c == &null {
            c = t
        }

        match c->kind {
            case TypeKind::GenericParamType {
                var *g = cast<GenericParamType>(c)
                return g->owner == rec && (g->param_index as usize) == index
            } case TypeKind::RecordType {
                var *r = cast<RecordType>(c)
                for var i: usize = 0; i < r->args.size(); ++i {
                    if !self._param_by_value(r->decl, i, depth + 1) {
                        continue
                    }

                    if self._type_uses_param(
                        *r->args.get(i),
                        rec,
                        index,
                        depth + 1,
                    ) {
                        return true
                    }
                }

                return false
            } case TypeKind::FixedArrayType {
                return self._type_uses_param(
                    cast<FixedArrayType>(c)->element,
                    rec,
                    index,
                    depth,
                )
            } case TypeKind::NullableType {
                return self._type_uses_param(
                    cast<NullableType>(c)->inner,
                    rec,
                    index,
                    depth,
                )
            } case TypeKind::QualifiedType {
                return self._type_uses_param(
                    cast<QualifiedType>(c)->inner,
                    rec,
                    index,
                    depth,
                )
            } default {
                return false
            }
        }
    }

    /// # Reporting

    /// The cycle is `_stack[grey ..]` plus the closing edge at `site`. Report
    /// it once, at the type the walk re-entered, with one note per step and,
    /// when the closing edge is a field typed exactly the record, a fix-it
    /// that holds it through a pointer.
    priv fn _report(self, grey: usize, site: SourceRange, fix_at: SourceLocation) {
        for var i: usize = grey; i < self._stack.size(); ++i {
            if self._index_of(self._reported, self._stack[i]) != usize::MAX {
                return // this cycle already has an error
            }
        }

        var *head = self._stack[grey]
        var hn    = self._decl_name(head)
        var msg = f"'{hn}' contains itself by value; its layout would have to include its own size"

        var b = self.sc->diag->report(
            DiagID::SC002E,
            head->range.start,
            msg.copy(),
        )

        b.first(head->range)

        // One note per by-value step, in path order. The edge INTO stack[i+1]
        // is the site recorded when stack[i+1] was pushed; the closing edge
        // back to `head` is the caller's site.
        for var i: usize = grey; i + 1 < self._stack.size(); ++i {
            var step = self._holds(self._stack[i], self._stack[i + 1])
            var at   = self._site[i + 1]
            b.note(DiagCode(DiagID::SC002N), at.start, step)->child_first(at)
        }

        var *tail = self._stack[self._stack.size() - 1]
        var last  = self._holds(tail, head) + ", closing the cycle"
        b.note(DiagCode(DiagID::SC002N), site.start, last)->child_first(site)
        if fix_at.is_valid() {
            b.insert(fix_at, "*", f"hold '{hn}' through a pointer")
        }

        b.emit()

        for var i: usize = grey; i < self._stack.size(); ++i {
            var *d = self._stack[i]
            self._reported.push(d)
            d->poison()
        }
    }

    /// `held`, only ever forward-declared, reached by value at `site` from
    /// the record on top of the stack. Reported once per edge: each record's
    /// edges are walked once (black), so no dedup set is needed. The note
    /// goes on the declaration `held` takes its body from: an instance's own
    /// range is its primary's, wrong when a body-less partial serves it.
    priv fn _report_incomplete(self, held: *Decl, site: SourceRange, fix_at: SourceLocation) {
        if self._stack.size() == 0 {
            return
        }

        var *owner = self._stack[self._stack.size() - 1]
        var on     = self._decl_name(owner)
        var hn     = self._decl_name(held)
        var b = self.sc->diag->report(
            DiagID::SC227E,
            site.start,
            f"'{on}' holds '{hn}' by value, but '{hn}' is only forward-declared, so its size is unknown",
        )

        b.first(site)
        var at = self.sc->body_range(held)
        b.note(
            DiagCode(DiagID::SC227N),
            at.start,
            f"'{hn}' is forward-declared here and never defined",
        )->child_first(at)
        if fix_at.is_valid() {
            b.insert(fix_at, "unsafe *", f"hold a pointer to '{hn}' instead")
        }

        b.emit()
    }

    /// # Small helpers

    /// "'A' holds 'B' by value", the one shape every path note takes.
    priv fn _holds(self, owner: *Decl, held: *Decl) -> string {
        var a = self._decl_name(owner)
        var b = self._decl_name(held)
        return f"'{a}' holds '{b}' by value"
    }

    priv fn _index_of(self, const v: [*Decl], d: *Decl) -> usize {
        for var i: usize = 0; i < v.size(); ++i {
            if (v)[i] == d {
                return i
            }
        }

        return usize::MAX
    }

    priv fn _decl_name(self, d: *Decl?) -> string {
        if d == &null {
            return "<null>"
        }

        return self._imm(decl_name_tok(d).imm)
    }

    priv fn _imm(self, imm: u32) -> string {
        if imm == u32::MAX {
            return "<?>"
        }

        return self.sc->imm_table()->get_ident(imm)
    }
}
