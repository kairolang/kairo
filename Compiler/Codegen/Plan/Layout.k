/// --- The Kairo Project ------------------------ Codegen/Plan/Layout.k --- ///
///
///   EmitPlan, part: layout queries. The record a declaration's layout is
///   read from (LayoutSpine), ADT records and anonymous unions, and whether a
///   value parameter's type reaches a template parameter by value, and the
///   records a generic value parameter's type needs complete wherever its
///   template is declared (value_param_record).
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

import AST::ASTSupport::FrozenList
import AST::DeclFacts
import AST::Kind::DeclKind::DeclKind
import AST::Kind::TypeKind::TypeKind
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinType,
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
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    NullableType,
    PointerType,
    TupleType,
    TypeExpr,
    ValueOp,
}
import Codegen::Plan::EmitPlan::{
    EmitPlan,
    VpNames,
}
import Codegen::Spell::Spell::Speller
import Support::NullAddr::is_null_addr

extend EmitPlan {
    /// # Layout queries (LayoutSpine + _admit_instance)

    /// The decl whose fields define a record's layout: an instance's pattern
    /// (its shell is empty until M2 fills it), and for an ADT enum its layout
    /// record (adt_record); the representative otherwise.
    fn layout_decl(self, d: *Decl?) -> *Decl? {
        return self.adt_record(self.defining_decl(d))
    }

    /// The rep of the decl that defines `d`: for an implicit instance, the
    /// partial specialization the registry selected for it, else its
    /// pattern (`Store<*i32>` has the partial's fields, not T's); `d`'s rep
    /// otherwise. An instance has no plan entry of its own, so whatever
    /// must follow its definition follows this decl's.
    fn defining_decl(self, d: *Decl?) -> *Decl? {
        var *r? = Speller::rep(d)
        if r == &null || !DeclFacts::decl_is_instance(r) {
            return r
        }

        var *e? = unwrap!(self._cg->instances)->entry_of(r)
        if e != &null && e->pattern != &null {
            return Speller::rep(e->pattern)
        }

        return Speller::rep(DeclFacts::decl_pattern(r))
    }

    /// The extension scope a record-targeted extension belongs to, keyed by
    /// TEMPLATE: the primary's layout decl for every form of it, so the
    /// record befriends every form's struct (friend_scopes_of). The structs
    /// themselves are told apart by name: `extend <> Store<bool>` and
    /// `extend <P> Store<*P>` each have one beside `extend <T> Store<T>`'s
    /// (Speller::ext_scope_name), or their statics would be C++ overloads.
    fn _scope_key(self, d: *Decl?) -> *Decl? {
        var *r? = Speller::rep(d)
        if r == &null {
            return &null
        }

        return self.adt_record(Speller::rep(DeclFacts::decl_pattern(r)))
    }

    /// THE redirect from an ADT enum to the record it is written as
    /// (EnumDecl::adt_layout). Every walk that reads a record's members comes
    /// through here (layout_decl, _expand_type, _needs_complete,
    /// _param_by_value_walk), so no two of them can disagree about whether an
    /// ADT is its variants or its record. A plain enum, every other decl, and an
    /// ADT whose record was never built (sema stopped before the lowerings) are
    /// themselves.
    fn adt_record(self, d: *Decl?) -> *Decl? {
        var *en? = dyn_cast_if_present<Declarations::EnumDecl>(d)
        if en == &null || !en->is_adt || en->adt_layout == &null {
            return d
        }

        return en->adt_layout
    }

    /// The anonymous union that field `f` (`is_anonymous_union`) declares. One
    /// resolver for every walk that sees through such a field: the plan's,
    /// LayoutSpine's and InterfaceEmitter's, so none of them can disagree on
    /// what the members are. A flag on a field whose type is anything else is a
    /// broken lowering, not a shape to tolerate.
    fn anon_union_of(self, f: *Declarations::FieldDecl) -> *Declarations::UnionDecl? {
        var u: *Declarations::UnionDecl? = null
        if f->type_ != &null && unwrap!(f->type_)->canonical != &null {
            var *c? = canon_unqual(unwrap!(f->type_)->canonical)
            if isa_and_present<RecordType>(c) {
                u = dyn_cast_if_present<Declarations::UnionDecl>(
                    Speller::rep(cast<RecordType>(unwrap!(c))->decl),
                )
            }
        }

        if u == &null || !u->is_anonymous {
            self._ice(
                f->range,
                "EmitPlan: a field marked is_anonymous_union whose type is not an anonymous union",
            )
        }

        return u
    }

    /// True iff `prim`'s layout reaches its `idx-th` generic parameter by
    /// value. `Box<T> { var v: T }` yes; `Box<T> { var p: *T }` no. Memoized.
    /// Recursion through another generic's field bottoms out at a depth cap
    /// and answers "by value", the safe direction (an over-strong edge can
    /// only trip the cycle assert, never miss a definition).
    /// param_by_value for argument `i` of an instance of `prim`, flat. An
    /// element of a pack-expanded variant's pack is held by value (a pack field
    /// is the pack itself), in the variant's `__kairo_pu` union, which the
    /// field walk does not see through: a header declaring a function that
    /// returns `Panic<T, E...>` needs every E complete (Compiler/Spec/Panic.md#the-c-view).
    fn _arg_by_value(self, prim: *Decl?, i: usize, held: bool = false) -> bool {
        var *en? = dyn_cast_if_present<Declarations::EnumDecl>(prim)
        if en != &null && en->is_adt {
            var p = DeclFacts::adt_pack_param(en)
            if p != usize::MAX && i >= p {
                return true
            }
        }

        return self.param_by_value(prim, i as u32, held)
    }

    /// With `held`, an argument of an imported template counts too
    /// (`Box<T> { var v: cxx::std::vector<T> }` yes): LayoutSpine::held.
    fn param_by_value(self, prim: *Decl?, idx_in: u32, held: bool = false) -> bool {
        if prim == &null {
            return false
        }

        // An instance's arguments past a pack's position are the pack's
        // elements (InstanceEntry::args, flat): each is held as the pack is.
        var idx = idx_in
        var pgs = DeclFacts::decl_generic_params(prim)
        for var i: usize = 0; i < pgs.size(); ++i {
            if !is_null_addr(pgs[i]) && pgs[i]->is_pack && (idx as usize) > i {
                idx = (i as u32)
                break
            }
        }

        // One question per record: an ADT asked as its enum or as its layout
        // record is the same one, so it gets one memo key.
        var *p?  = self.layout_decl(prim)
        var addr = ((if (p != null) => (unwrap!(p) as usize) else => (0 as usize)) as u64)
        // The record's ordinal, not its address: ordinal, index and `held`
        // fit one key with no two questions alike and no DenseMap sentinel.
        var id = self._pbv_ids.try_emplace(addr, self._pbv_ids.size() as u64).first->second
        var key = id << 33 | (idx as u64) << 1 | (if (held) => (1 as u64) else => (0 as u64))
        var hit = self._pbv_memo.find(key)
        if hit != self._pbv_memo.end() {
            return hit->second != 0
        }

        if self._pbv_depth > 32 {
            return true
        }

        self._pbv_depth += 1
        var ans = self._param_by_value_walk(p, idx, held)
        self._pbv_depth -= 1
        self._pbv_memo.try_emplace(key, ans as u8)
        return ans
    }

    /// An ADT's fields are its layout record's (adt_record). `prim` stays what
    /// a generic parameter's owner is compared against (_type_reaches_param).
    priv fn _param_by_value_walk(self, prim: *Decl?, idx: u32, held: bool) -> bool {
        var *rec? = self.adt_record(prim)
        match unwrap!(rec)->kind {
            case DeclKind::ClassDecl {
                var *n = cast<Declarations::ClassDecl>(unwrap!(rec))
                if self._edges_reach_param(&n->derives_list, prim, idx, held) {
                    return true
                }

                return self._fields_reach_param(&n->fields, prim, idx, held)
            } case DeclKind::StructDecl {
                return self._fields_reach_param(
                    &cast<Declarations::StructDecl>(unwrap!(rec))->fields,
                    prim,
                    idx,
                    held,
                )
            } case DeclKind::UnionDecl {
                return self._fields_reach_param(
                    &cast<Declarations::UnionDecl>(unwrap!(rec))->fields,
                    prim,
                    idx,
                    held,
                )
            } case DeclKind::EnumDecl {
                var *n = cast<Declarations::EnumDecl>(unwrap!(rec))
                for var i: usize = 0; i < n->variants.size(); ++i {
                    var *v = *n->variants.get(i)
                    if !is_null_addr(v) && self._fields_reach_param(&v->payload, prim, idx, held) {
                        return true
                    }
                }

                return false
            } default {
                return false
            }
        }
    }

    priv fn _edges_reach_param(self,
                               list: *FrozenList<Declarations::InheritEdge>,
                               prim: *Decl?,
                               idx:  u32,
                               held: bool) -> bool {
        for var i: usize = 0; i < list->size(); ++i {
            var *e = list->get(i)
            if !is_null_addr(e) && self._type_reaches_param(e->base, prim, idx, held) {
                return true
            }
        }

        return false
    }

    priv fn _fields_reach_param(self,
                                list: *FrozenList<*Declarations::FieldDecl>,
                                prim: *Decl?,
                                idx:  u32,
                                held: bool) -> bool {
        for var i: usize = 0; i < list->size(); ++i {
            var *f = *list->get(i)
            if is_null_addr(f) {
                continue
            }

            // An anonymous union's members are stored in the record by value.
            if f->is_anonymous_union {
                if self._fields_reach_param(
                    &unwrap!(self.anon_union_of(f))->fields,
                    prim,
                    idx,
                    held,
                ) {
                    return true
                }

                continue
            }

            if self._type_reaches_param(f->type_, prim, idx, held) {
                return true
            }
        }

        return false
    }

    priv fn _type_reaches_param(self, t: *Type?, prim: *Decl?, idx: u32, held: bool) -> bool {
        if t == &null {
            return false
        }

        var *c? = t->canonical
        if c == &null {
            c = t
        }

        match c->kind {
            case TypeKind::QualifiedType {
                return self._type_reaches_param(
                    cast<QualifiedType>(c)->inner,
                    prim,
                    idx,
                    held,
                )
            } case TypeKind::NullableType {
                return self._type_reaches_param(
                    cast<NullableType>(c)->lowered,
                    prim,
                    idx,
                    held,
                )
            } case TypeKind::GenericParamType {
                var *g = cast<GenericParamType>(c)
                // Both through layout_decl: walking an ADT's record, `prim` is
                // that record while T's owner is the enum.
                return self.layout_decl(g->owner) == self.layout_decl(prim) && g->param_index == idx
            } case TypeKind::RecordType {
                var *r  = cast<RecordType>(c)
                var *d? = self.layout_decl(r->decl)
                // A payload struct is laid out inside its ADT (LayoutSpine::reaches).
                var *ps? = dyn_cast_if_present<Declarations::StructDecl>(d)
                if ps != &null && ps->is_adt_payload {
                    return self._fields_reach_param(
                        &ps->fields,
                        prim,
                        idx,
                        held,
                    )
                }

                for var i: usize = 0; i < r->args.size(); ++i {
                    if !(held && DeclFacts::decl_is_imported(d))
                        && !self.param_by_value(d, i as u32, held) {
                        continue
                    }

                    if self._type_reaches_param(
                        *r->args.get(i),
                        prim,
                        idx,
                        held,
                    ) {
                        return true
                    }
                }

                return false
            } case TypeKind::TupleType {
                var *tp = cast<TupleType>(c)
                for var i: usize = 0; i < tp->elements.size(); ++i {
                    if self._type_reaches_param(
                        *tp->elements.get(i),
                        prim,
                        idx,
                        held,
                    ) {
                        return true
                    }
                }

                return false
            } case TypeKind::FixedArrayType {
                return self._type_reaches_param(
                    cast<FixedArrayType>(c)->element,
                    prim,
                    idx,
                    held,
                )
            } default {
                return false
            }
        }
    }

    /// The records `who`'s generic value parameters have as types (Compiler/Spec/Eval.md
    /// 7e, a plain enum included), each as its rep, into `out`. A record
    /// specialization adds its primary's: it is declared after the primary,
    /// and its pattern spells those parameters' values (`G<Mode::B, P*>`).
    fn value_param_records(self, who: *Decl?, out: *[*Decl]) {
        if who == &null {
            return
        }

        var heads: [*Decl]
        heads.push(unwrap!(who))
        if Speller::is_record_spec(who) {
            var *prim? = Speller::rep(DeclFacts::decl_instantiated_from(who))
            if prim != &null && prim != who {
                heads.push(unwrap!(prim))
            }
        }

        for var h: usize = 0; h < heads.size(); ++h {
            var gps = DeclFacts::decl_generic_params(heads[h])
            for var i: usize = 0; i < gps.size(); ++i {
                var *gp = gps[i]
                if is_null_addr(gp)
                    || !gp->is_const_param
                    || gp->value_type == &null
                    || unwrap!(gp->value_type)->canonical == &null {
                    continue
                }

                self._value_records(unwrap!(gp->value_type)->canonical, out)
            }
        }
    }

    /// The records a value of type `t` is made of: an array's element, a
    /// tuple's elements with the tuple, and `byte`'s class.
    priv fn _value_records(self, t: *Type?, out: *[*Decl]) {
        var *c? = canon_unqual(t)
        if isa_and_present<FixedArrayType>(c) {
            self._value_records(cast<FixedArrayType>(unwrap!(c))->element, out)
            return
        }

        // `byte` is a class of the library
        var *bt? = dyn_cast_if_present<BuiltinType>(c)
        if bt != &null && bt->lang_decl != &null {
            out->push(unwrap!(Speller::rep(bt->lang_decl)))
            return
        }

        if !isa_and_present<RecordType>(c) {
            return
        }

        var *rt = cast<RecordType>(unwrap!(c))
        for var i: usize = 0; i < rt->args.size(); ++i {
            self._value_records(*rt->args.get(i), out)
        }

        // `<eval C: Cfg<i32>>`: Cfg's definition (or the partial
        // Cfg<i32> takes) comes first.
        var *r? = self.defining_decl(rt->decl)
        if r != &null {
            out->push(unwrap!(r))
        }
    }

    /// `who` has a generic value parameter whose type is a record
    /// (value_param_records): `dep` that record, or with `dep` null, any.
    /// C++ needs that class complete at every declaration of the template,
    /// its forward one included.
    fn value_param_record(self, who: *Decl?, dep: *Decl?) -> bool {
        var recs: [*Decl]
        self.value_param_records(who, &recs)
        for var i: usize = 0; i < recs.size(); ++i {
            if dep == &null || recs[i] == dep {
                return true
            }
        }

        return false
    }

    /// `who`'s VpNames, walked once and memoized: each class `dep` for
    /// which `who`'s definition names a template over a value parameter of
    /// class `dep` (value_param_record), in any position: bases, fields,
    /// method returns, non-self and generic value parameters, through pointers and
    /// arguments to a fixed depth (vp), and each record it names as the
    /// owner of a nested type (nest). Such a template is declared only once
    /// `dep` is complete (InterfaceEmitter::_vp_fwd_decls), so `who`'s
    /// definition follows `dep`'s even where its layout does not.
    fn _vp_row(self, who: *Decl?) -> usize {
        var key = ((if (who != null) => (unwrap!(who) as usize) else => (0 as usize)) as u64)
        var hit = self._vp_memo.find(key)
        if hit != self._vp_memo.end() {
            return hit->second as usize
        }

        var row = VpNames()
        var *rec? = self.adt_record(who)
        var fields:  *FrozenList<*Declarations::FieldDecl>?    = null
        var methods: *FrozenList<*Declarations::FunctionDecl>? = null
        match unwrap!(rec)->kind {
            case DeclKind::ClassDecl {
                var *n = cast<Declarations::ClassDecl>(unwrap!(rec))
                for var i: usize = 0; i < n->derives_list.size(); ++i {
                    var *e = n->derives_list.get(i)
                    if !is_null_addr(e) {
                        self._vp_collect(e->base, 0, &row)
                    }
                }

                fields  = &n->fields
                methods = &n->methods
            } case DeclKind::StructDecl {
                fields  = &cast<Declarations::StructDecl>(unwrap!(rec))->fields
                methods = &cast<Declarations::StructDecl>(unwrap!(rec))->methods
            } case DeclKind::UnionDecl {
                fields  = &cast<Declarations::UnionDecl>(unwrap!(rec))->fields
                methods = &cast<Declarations::UnionDecl>(unwrap!(rec))->methods
            }
            default { }
        }

        if fields != &null {
            for var i: usize = 0; i < fields->size(); ++i {
                var *f = *fields->get(i)
                if !is_null_addr(f) {
                    self._vp_collect(f->type_, 0, &row)
                }
            }

            for var i: usize = 0; i < unwrap!(methods)->size(); ++i {
                var *m = *unwrap!(methods)->get(i)
                if is_null_addr(m) {
                    continue
                }

                self._vp_params(m, &row)
                self._vp_collect(m->return_type, 0, &row)
                for var j: usize = 0; j < m->params.size(); ++j {
                    var *p = *m->params.get(j)
                    if !is_null_addr(p) && !p->is_self {
                        self._vp_collect(p->type_, 0, &row)
                    }
                }
            }
        }

        var at = self._vp_rows.size()
        self._vp_rows.push(row)
        self._vp_memo.try_emplace(key, at as u64)
        return at
    }

    /// The records the value parameters of template `d` have as types.
    priv fn _vp_params(self, d: *Decl?, row: *VpNames) {
        var vrecs: [*Decl]
        self.value_param_records(d, &vrecs)
        for var i: usize = 0; i < vrecs.size(); ++i {
            row->vp.insert(vrecs[i] as usize as u64)
        }
    }

    priv fn _vp_collect(self, t: *Type?, depth: u32, row: *VpNames) {
        if t == &null || depth > (16 as u32) {
            return
        }

        var *c? = t->canonical
        if c == &null {
            c = t
        }

        var d1 = depth + (1 as u32)
        match c->kind {
            case TypeKind::QualifiedType {
                self._vp_collect(cast<QualifiedType>(c)->inner, d1, row)
            } case TypeKind::PointerType {
                self._vp_collect(cast<PointerType>(c)->pointee, d1, row)
            } case TypeKind::CXXLValueRefType {
                self._vp_collect(cast<CXXLValueRefType>(c)->referee, d1, row)
            } case TypeKind::CXXRValueRefType {
                self._vp_collect(cast<CXXRValueRefType>(c)->referee, d1, row)
            } case TypeKind::NullableType {
                self._vp_collect(cast<NullableType>(c)->lowered, d1, row)
            } case TypeKind::FixedArrayType {
                self._vp_collect(cast<FixedArrayType>(c)->element, d1, row)
                self._vp_collect(cast<FixedArrayType>(c)->extent_param, d1, row)
            } case TypeKind::TupleType {
                var *tp = cast<TupleType>(c)
                for var i: usize = 0; i < tp->elements.size(); ++i {
                    self._vp_collect(*tp->elements.get(i), d1, row)
                }
            } case TypeKind::FunctionPointerType {
                var *fp = cast<FunctionPointerType>(c)
                for var i: usize = 0; i < fp->params.size(); ++i {
                    self._vp_collect(*fp->params.get(i), d1, row)
                }

                self._vp_collect(fp->return_type, d1, row)
            } case TypeKind::RecordType {
                var *r  = cast<RecordType>(c)
                var *d? = Speller::rep(r->decl)
                if d != &null {
                    // The template (or partial) that defines the named
                    // record, for any dep.
                    self._vp_params(self.defining_decl(d), row)

                    // A nested type's outermost owner (d != dep there, so only
                    // an owner that is not d itself).
                    var *o = self._outermost_type(d)
                    if o != d {
                        row->nest.insert(o as usize as u64)
                    }
                }

                for var i: usize = 0; i < r->args.size(); ++i {
                    self._vp_collect(*r->args.get(i), d1, row)
                }
            } case TypeKind::TypeExpr {
                // `sizeof P` in a value is read where the type is spelled.
                var *v = cast<TypeExpr>(c)
                if v->is_value && (v->vop == ValueOp::SizeOf || v->vop == ValueOp::AlignOf) {
                    var recs: [*Decl]
                    self._value_records(v->vops[0], &recs)
                    for var i: usize = 0; i < recs.size(); ++i {
                        row->vp.insert(recs[i] as usize as u64)
                    }
                }

                for var i: usize = 0; i < v->vops.size(); ++i {
                    if isa<TypeExpr>(v->vops[i]) {
                        self._vp_collect(v->vops[i], d1, row)
                    }
                }
            }
            default { }
        }
    }
}
