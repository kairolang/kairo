/// --- The Kairo Project --------------------- Sema/Type/Substitution.k --- ///
///
/// Generic-parameter bindings and their substitution into a type:
/// `Foo<i32>` seeds T := i32, and `[T]` then reads `[i32]`.
///
///   \detail
///     The half of deduction that needs no argument: an instance's own
///     arguments (bind_from_record) say what its pattern's parameters are,
///     and substitute() rewrites a pattern-side canonical with them. A
///     concrete record result goes through the registry, so it IS the
///     instance decl.
///
///     Split out of Deduction so the layer below it can substitute too:
///     Conversion is what Deduction ranks with, so it cannot import
///     Deduction, yet a derived-to-base test between two instances needs
///     the derived instance's bases read through its arguments
///     (derives_from). Deduction derives this class and adds unification.
///
///     Facts only (Compiler/Spec/Generics.md#decisions): nothing here re-types a body. What an
///     instance means is the pattern's declared data with the arguments
///     substituted in.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "atomic"
ffi "c++" import "vector"

import AST::ASTSupport::{
    FrozenList,
    create_empty_frozen_list,
}
import AST::Context::DeclContext::DeclContextKind
import AST::Context::SymbolTable::DeclName
import AST::DeclFacts::{
    decl_generic_params,
    decl_implements,
    decl_is_ctor_requirement,
    decl_type_owner,
}
import AST::Kind::TypeKind::TypeKind
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    AssocType,
    BoundsState,
    QUAL_CONST,
    QualifiedType,
    RecordType,
    canon_quals,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    isa,
}
import AST::Node::Declarations::{
    ClassDecl,
    ComposeState,
    ExtensionDecl,
    FunctionDecl,
    GenericParamDecl,
    InheritEdge,
    InterfaceDecl,
    Requirement,
    StructDecl,
    TypeAliasDecl,
}
import AST::Node::Expressions::ConstraintExpr
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    MapType,
    NullableType,
    PointerType,
    SetType,
    TypeExpr,
    ValueOp,
    VectorType,
}
import AST::ParamMode::ParamMode
import Sema::Check::ConstEval::ConstEval
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Sema::Type::TypeUtil::TypeUtil
import Token::TokenKind::TokenKind

pub class DeducedBinding {
    pub var owner: unsafe *Decl = &null
    pub var index: u32          = 0
    pub var ty:    unsafe *Type = &null
    fn DeducedBinding(self) { }
}

/// `t` with every type `same` equates read as one type: `same` is
/// pairs (kept, replaced) as SemaContext::same_types holds them, and null
/// names that list itself. `t` when nothing applies.
pub fn unified_through(sc:   unsafe *SemaContext,
                       t:    unsafe *Type,
                       same: unsafe *cxx::std::vector<unsafe *Type>) -> unsafe *Type {
    if t == &null || sc == &null || !t->is_dependent() {
        return t
    }

    var unsafe *facts = if (same != &null) => (same) else => unsafe &sc->same_types
    if facts->empty() {
        return t
    }

    var s = Substitution(sc)
    s.keep_unbound = true
    s.same         = facts
    var unsafe *cur = t
    // A later equality may name what an earlier one kept.
    for var round = 0; round < 4; ++round {
        var unsafe *next = s.substitute(cur)
        if next == &null || next == cur {
            break
        }

        cur = next
    }

    return cur
}

pub class Substitution {
    pub var sc:       unsafe *SemaContext
    pub var tu:       TypeUtil
    pub var bindings: cxx::std::vector<DeducedBinding>
    /// Type packs: one `ty == null` row OPENS a pack (owner, index): it is
    /// bound, possibly to nothing, and each later row with a type is one
    /// element, in argument order. A pack is one parameter with many types,
    /// which `bindings` (one type per parameter) cannot hold.
    pub var packs: cxx::std::vector<DeducedBinding>
    /// substitute() keeps a parameter it has no binding for instead of
    /// failing: for reading a declaration's type at SOME of its parameters
    /// (an associated type's bound at its interface's arguments, while the
    /// base it is read for is still the caller's `T`). Off for deduction,
    /// where an unbound callee parameter must stay a failure.
    pub var keep_unbound: bool = false
    /// Pairs (kept, replaced) of canonical unqualified types: substitute()
    /// answers `kept` for `replaced`, wherever it stands in a type. Null
    /// for every use but Conversion::unified.
    pub var same: unsafe *cxx::std::vector<unsafe *Type> = &null

    fn Substitution(self) {
        self.sc = &null
    }

    fn Substitution(self, sc: unsafe *SemaContext) {
        self.sc = sc
        self.tu = TypeUtil(sc)
    }

    fn lookup(self, owner: unsafe *Decl, index: u32) -> unsafe *Type {
        for var i: usize = 0; i < self.bindings.size(); ++i {
            var *b = &self.bindings[i]
            if b->owner == owner && b->index == index {
                return b->ty
            }
        }

        return &null
    }

    /// Argument `i` of record `r` when it is the stand-in for a default
    /// of an imported primary (the primary's own parameter) and `placed`,
    /// the arguments before it already substituted, are all concrete: that
    /// default over them (`allocator<i32>` for `vector<i32, _Allocator>`).
    /// Null otherwise, and the argument is substituted as any other.
    priv fn _cxx_default_arg(self,
                             r:      unsafe *RecordType,
                             placed: unsafe *cxx::std::vector<unsafe *Type>,
                             i:      usize) -> unsafe *Type {
        var unsafe *g = dyn_cast<GenericParamType>(canon_unqual(r->args[i]))
        if g == &null || g->is_pack || g->owner == &null {
            return &null
        }

        var unsafe *primary = NameLookup::representative(
            self.tu.pattern_of(r->decl),
        )

        if primary == &null
            || NameLookup::representative(g->owner) != primary
            || !MemberLookup::primary_is_imported(primary)
            || (g->param_index as usize) != i
            || placed->size() != i {
            return &null
        }

        var gps = decl_generic_params(primary)
        if i >= gps.size() || gps[i] == &null || gps[i]->default_type == &null {
            return &null
        }

        var unsafe *dc = gps[i]->default_type->canonical
        if dc == &null {
            return &null
        }

        var sub = Substitution(self.sc)
        for var j: usize = 0; j < i; ++j {
            var unsafe *a = (*placed)[j]
            if a == &null || a->is_dependent() || a->is_instantiation_dependent() {
                return &null
            }

            sub.bind(primary, j as u32, a)
        }

        var unsafe *out = sub.substitute(dc)
        if out == &null || out->is_dependent() || out->is_instantiation_dependent() {
            return &null
        }

        return out
    }

    /// False on a conflicting rebind.
    fn bind(self, owner: unsafe *Decl, index: u32, ty: unsafe *Type) -> bool {
        if ty == &null {
            return false
        }

        var unsafe *prev = self.lookup(owner, index)
        if prev != &null {
            return prev == ty
                || unified_through(self.sc, prev, &null) == unified_through(
                    self.sc,
                    ty,
                    &null,
                )
        }

        var b = DeducedBinding()
        b.owner = owner
        b.index = index
        b.ty    = ty
        self.bindings.push_back(b)
        return true
    }

    /// Bind `from`'s generic parameters to `to`'s, position by position,
    /// so substitute() reads a type written over `from`'s parameters as one
    /// over `to`'s: two same-shape generic declarations compared up to the
    /// names of their parameters (a generic `where` group, Compiler/Spec/Generics.md#where-groups-on-generic-functions).
    /// False when the lists differ in length or a position differs in kind
    /// (`: class` against none, a type against a value parameter). Value
    /// parameters are alpha-equal when their declared types are one
    /// canonical (`<eval N: usize>` against `<eval M: usize>`), as in
    /// bind_redecl. A pack is not compared, so none is alpha-equal.
    fn bind_alpha(self, to: unsafe *Decl, from: unsafe *Decl) -> bool {
        var tp = decl_generic_params(to)
        var fp = decl_generic_params(from)
        if tp.size() == 0 || tp.size() != fp.size() {
            return false
        }

        var unsafe *tr = NameLookup::representative(to)
        var unsafe *fr = NameLookup::representative(from)
        for var i: usize = 0; i < tp.size(); ++i {
            var unsafe *a = tp[i]
            var unsafe *b = fp[i]
            if a == &null || b == &null {
                return false
            }

            if a->is_pack || b->is_pack {
                return false
            }

            if a->is_const_param != b->is_const_param {
                return false
            }

            if a->kind_bound != b->kind_bound {
                return false
            }

            if a->is_const_param {
                if a->value_type == &null || b->value_type == &null {
                    return false
                }

                var unsafe *va = a->value_type->canonical
                var unsafe *vb = b->value_type->canonical
                if va == &null || vb == &null || canon_unqual(va) != canon_unqual(vb) {
                    return false
                }
            }

            if !self.bind(
                fr,
                i as u32,
                self.sc->types->generic_param(tr, i as u32, false),
            ) {
                return false
            }
        }

        return true
    }

    /// bind_alpha for two declarations of ONE generic function (a forward
    /// declaration and its definition, RedeclMerge): the same, plus value
    /// parameters, which are alpha-equal when their declared types are one
    /// canonical (`<eval N: usize>` against `<eval M: usize>`). Each decl's
    /// parameters are keyed on the DECL ITSELF, not its representative: T
    /// built them before R linked anything, when every function was its own
    /// representative, and a chain linked since would point elsewhere.
    /// Packs still answer false. Bounds are not compared: a disagreement
    /// there is the caller's error, not a different entity.
    fn bind_redecl(self, to: unsafe *Decl, from: unsafe *Decl) -> bool {
        var tp = decl_generic_params(to)
        var fp = decl_generic_params(from)
        if tp.size() == 0 || tp.size() != fp.size() {
            return false
        }

        for var i: usize = 0; i < tp.size(); ++i {
            var unsafe *a = tp[i]
            var unsafe *b = fp[i]
            if a == &null || b == &null {
                return false
            }

            if a->is_pack || b->is_pack {
                return false
            }

            if a->is_const_param != b->is_const_param {
                return false
            }

            if a->kind_bound != b->kind_bound {
                return false
            }

            if a->is_const_param {
                if a->value_type == &null || b->value_type == &null {
                    return false
                }

                var unsafe *va = a->value_type->canonical
                var unsafe *vb = b->value_type->canonical
                if va == &null || vb == &null || canon_unqual(va) != canon_unqual(vb) {
                    return false
                }
            }

            if !self.bind(
                from,
                i as u32,
                self.sc->types->generic_param(to, i as u32, false),
            ) {
                return false
            }
        }

        return true
    }

    /// Open the type pack (owner, index): it is bound from here on, to the
    /// elements push_pack adds (none is an empty pack).
    fn open_pack(self, owner: unsafe *Decl, index: u32) {
        if self.pack_open(owner, index) {
            return
        }

        var b = DeducedBinding()
        b.owner = owner
        b.index = index
        b.ty    = &null
        self.packs.push_back(b)
    }

    fn pack_open(self, owner: unsafe *Decl, index: u32) -> bool {
        for var i: usize = 0; i < self.packs.size(); ++i {
            var *b = &self.packs[i]
            if b->owner == owner && b->index == index && b->ty == &null {
                return true
            }
        }

        return false
    }

    /// One more element of the open pack (owner, index).
    fn push_pack(self, owner: unsafe *Decl, index: u32, ty: unsafe *Type) {
        if ty == &null {
            return
        }

        self.open_pack(owner, index)
        var b = DeducedBinding()
        b.owner = owner
        b.index = index
        b.ty    = ty
        self.packs.push_back(b)
    }

    /// The elements of pack (owner, index), appended to `out` in order;
    /// false when the pack was never opened.
    fn pack_elems(self,
                  owner: unsafe *Decl,
                  index: u32,
                  out:   unsafe *cxx::std::vector<unsafe *Type>) -> bool {
        if !self.pack_open(owner, index) {
            return false
        }

        for var i: usize = 0; i < self.packs.size(); ++i {
            var unsafe *b = unsafe &self.packs[i]
            if b->owner == owner && b->index == index && b->ty != &null {
                out->push_back(b->ty)
            }
        }

        return true
    }

    /// Seed from an instance: `Foo<i32>` binds Foo's params positionally,
    /// and a pack parameter takes every argument from its position on
    /// (InstanceEntry::args keeps packs flat, at the tail). Its bases'
    /// parameters too, as the instance sees them: a member a generic BASE
    /// declares (`class Seven derives Mixin<Seven>`, Mixin's `fn me(self)
    /// -> *X`) reads through the receiver as X := Seven, where leaving
    /// it as X would reach codegen unbound. Bindings are keyed by the declaring
    /// pattern, so a base's never collide with the record's own; the same
    /// template reached twice at different arguments keeps the first (C++
    /// finds such a member ambiguous anyway).
    fn bind_from_record(self, rec: unsafe *Type) {
        self.bind_own(rec)
        self._bind_bases(rec, 0)
    }

    /// `rec`'s own parameters only (bind_from_record without the bases).
    fn bind_own(self, rec: unsafe *Type) {
        var unsafe *d = self.tu.record_decl(rec)
        if d == &null {
            return
        }

        var unsafe *pat = NameLookup::representative(self.tu.pattern_of(d))
        var        args = self.tu.record_args(rec)
        var        gps  = self.tu.generic_params_of(pat)
        for var i: usize = 0; i < args.size(); ++i {
            if i < gps.size() && gps[i] != &null && gps[i]->is_pack {
                self.open_pack(pat, gps[i]->index)
                for var k: usize = i; k < args.size(); ++k {
                    self.push_pack(pat, gps[i]->index, args[k])
                }

                break
            }

            self.bind(pat, i as u32, args[i])
        }

        if args.size() < gps.size() && gps[args.size()] != &null && gps[args.size()]->is_pack {
            self.open_pack(pat, gps[args.size()]->index) // `R<i32>` of `<T, ...E>`: E is empty.
        }

        // A member of a partial specialization is typed over the PARTIAL's
        // parameters, which the args above do not bind: `Store<*i32>` is
        // T := *i32 for the primary but P := i32 for `<P> Store<*P>`.
        var        pargs = cxx::std::vector<unsafe *Type>()
        var unsafe *part = self.sc->record_partial(rec, unsafe &pargs)
        if part != &null {
            for var i: usize = 0; i < pargs.size(); ++i {
                self.bind(part, i as u32, pargs[i])
            }
        }

        // `L<i32>::P`: P's own members are typed over L's parameters, which
        // the enclosing instance binds (GH#91).
        var unsafe *ru = dyn_cast<RecordType>(canon_unqual(rec))
        if ru != &null && ru->outer != &null {
            self.bind_from_record(ru->outer)
        }
    }

    /// `owner`'s generic parameters `gps` bound to the positional
    /// arguments `args` (defaults already filled in, GenericArgs::collect):
    /// each parameter takes the next argument and a pack takes every one
    /// left, none being an empty pack. False when a parameter that is not a
    /// pack has no argument; the parameters before it stay bound. Keyed by
    /// `owner` as given: a caller whose body may name a redeclaration's
    /// parameters binds the representative as well.
    pub fn bind_params(self,
                       owner:      unsafe *Decl,
                       gps:        FrozenList<unsafe *GenericParamDecl>,
                       const args: cxx::std::vector<unsafe *Type>) -> bool {
        var at: usize = 0
        for var i: usize = 0; i < gps.size(); ++i {
            var unsafe *gp = gps[i]
            if gp == &null {
                continue
            }

            if gp->is_pack {
                self.open_pack(owner, gp->index)
                for var k: usize = at; k < args.size(); ++k {
                    self.push_pack(owner, gp->index, args[k])
                }

                at = args.size()
                continue
            }

            if at >= args.size() {
                return false
            }

            self.bind(owner, gp->index, args[at])
            at += 1
        }

        return true
    }

    /// Every generic base of record `rec`, read through `rec`'s arguments
    /// hop by hop (derives_from's walk), binds its pattern's parameters.
    priv fn _bind_bases(self, rec: unsafe *Type, depth: u32) {
        if depth > 32 {
            return
        }

        var unsafe *r = canon_unqual(rec)
        if r == &null || !isa<RecordType>(r) {
            return
        }

        var unsafe *body = self.sc->record_body(r)
        if body == &null {
            return
        }

        var bases = self._bases_of(NameLookup::representative(body))
        for var i: usize = 0; i < bases.size(); ++i {
            var unsafe *c = self.base_through(r, bases.get(i))
            if c == &null {
                continue
            }

            if self.tu.record_args(c).size() > 0 {
                self.bind_own(c)
            }

            self._bind_bases(c, depth + 1)
        }
    }

    /// # substitute

    /// `t` with every bound generic param replaced. Null when a param is
    /// still unbound or a component is not canonical. A concrete record
    /// result goes through the registry so `Foo<i32>` is the instance decl.
    fn substitute(self, t: unsafe *Type) -> unsafe *Type {
        if t == &null {
            return &null
        }

        // A member type of a generic record named as its owner's current
        // instantiation is no parameter, yet reads through the owner's
        // bindings (`P` through `L<i32>` is `L<i32>::P`).
        if !t->is_dependent() && !t->in_generic_owner() {
            return t
        }

        if self.same != &null {
            for var i: usize = 0; i + 1 < self.same->size(); i += 2 {
                if (*self.same)[i + 1] == t {
                    return (*self.same)[i]
                }
            }
        }

        match t->kind {
            case TypeKind::GenericParamType {
                var unsafe *g = cast<GenericParamType>(t)
                var unsafe *b = self.lookup(g->owner, g->param_index)
                if b == &null && self.keep_unbound {
                    return t
                }

                return b // null = unbound, stays dependent for the caller to notice.
            } case TypeKind::PointerType {
                var unsafe *p = self.substitute(cast<PointerType>(t)->pointee)
                if p == &null {
                    return &null
                }

                return self.sc->types->pointer(
                    p,
                    cast<PointerType>(t)->is_unsafe,
                )
            } case TypeKind::CXXLValueRefType {
                // An imported template's `const T&` / `T&` (std::max,
                // std::forward's result). Without these two arms the
                // default arm returned null, so the call typed as unknown
                // with no diagnostic, and a `var x = std::max(a, b)` reached
                // codegen with no type (I011W, then an EmitIR gate ICE on
                // the first member access through it).
                var unsafe *r = self.substitute(
                    cast<CXXLValueRefType>(t)->referee,
                )

                if r == &null {
                    return &null
                }

                return self.sc->types->cxx_lref(r)
            } case TypeKind::CXXRValueRefType {
                var unsafe *r = self.substitute(
                    cast<CXXRValueRefType>(t)->referee,
                )

                if r == &null {
                    return &null
                }

                return self.sc->types->cxx_rref(r)
            } case TypeKind::NullableType {
                var unsafe *i = self.substitute(cast<NullableType>(t)->inner)
                if i == &null {
                    return &null
                }

                return self.sc->types->nullable(i)
            } case TypeKind::VectorType {
                var unsafe *e = self.substitute(cast<VectorType>(t)->element)
                if e == &null {
                    return &null
                }

                // null when the lang item is unbound: a poisoned component,
                // which reads here as no-match, exactly like any other.
                return self.tu.vector_of(e)
            } case TypeKind::SetType {
                var unsafe *e = self.substitute(cast<SetType>(t)->element)
                if e == &null {
                    return &null
                }

                return self.tu.set_of(e)
            } case TypeKind::MapType {
                var unsafe *k = self.substitute(cast<MapType>(t)->key)
                var unsafe *v = self.substitute(cast<MapType>(t)->value)
                if k == &null || v == &null {
                    return &null
                }

                return self.tu.map_of(k, v)
            } case TypeKind::FixedArrayType {
                var unsafe *a = cast<FixedArrayType>(t)
                var unsafe *e = self.substitute(a->element)
                if e == &null {
                    return &null
                }

                // `[T; N]` for a value parameter N: its value is the extent
                // (Compiler/Spec/Eval.md#generic-value-parameters); still a parameter, still dependent.
                if a->extent_param != &null {
                    var unsafe *x = self.substitute(a->extent_param)
                    if x == &null {
                        return &null
                    }

                    var unsafe *v = dyn_cast<TypeExpr>(x)
                    if v != &null && v->is_exact() && !v->vneg {
                        return self.sc->types->array(e, v->vmag)
                    }

                    // Still a parameter, or an expression C++ computes
                    // (Compiler/Spec/Eval.md#value-nodes): the extent stays that node.
                    if isa<GenericParamType>(x) || v != &null && v->is_value && !v->is_exact() {
                        return self.sc->types->array_of_param(e, x)
                    }

                    return &null
                }

                if a->is_incomplete { // `T[]` stays unbounded.
                    return self.sc->types->incomplete_array(e)
                }

                return self.sc->types->array(e, a->size_bits as u64)
            } case TypeKind::FunctionPointerType {
                var unsafe *f = cast<FunctionPointerType>(t)
                var        ps = cxx::std::vector<unsafe *Type>()
                var        ms = cxx::std::vector<ParamMode>()
                for var i: usize = 0; i < f->params.size(); ++i {
                    var unsafe *p = self.substitute(f->params[i])
                    if p == &null {
                        return &null
                    }

                    ps.push_back(p)
                    ms.push_back(f->modes[i]) // modes survive substitution unchanged.
                }

                var r: unsafe *Type = &null
                if f->return_type != &null {
                    r = self.substitute(f->return_type)
                    if r == &null {
                        return &null
                    }
                }

                // The effect survives substitution; a `fn` type whose set
                // names a generic parameter is gated (PanicEffectChecking),
                // so its set is concrete.
                var pset = cxx::std::vector<unsafe *Type>()
                for var i: usize = 0; i < f->panic_set.size(); ++i {
                    pset.push_back(f->panic_set[i])
                }

                return self.sc->types->func(
                    unsafe &ps,
                    unsafe &ms,
                    r,
                    f->canon_panics,
                    unsafe &pset,
                    f->is_raw,
                    f->call_conv,
                )
            } case TypeKind::QualifiedType {
                var unsafe *q = cast<QualifiedType>(t)
                var unsafe *i = self.substitute(q->inner)
                if i == &null {
                    return &null
                }

                return self.sc->types->qualified(i, q->quals)
            } case TypeKind::RecordType {
                var unsafe *r     = cast<RecordType>(t)
                var unsafe *outer = r->outer
                if outer != &null {
                    if outer->is_dependent() || outer->in_generic_owner() {
                        outer = self.substitute(outer)
                        if outer == &null {
                            return &null
                        }
                    }
                } else if t->in_generic_owner() {
                    outer = self._owner_through(r->decl) // null: the owners' parameters are not bound here.
                }

                var args = cxx::std::vector<unsafe *Type>()
                var dep  = false
                for var i: usize = 0; i < r->args.size(); ++i {
                    // A C++ default its primary's own param stands in for
                    // (GenericArgs: `vector<T>`'s `allocator<T>` while T is
                    // a generic's parameter) is the default again once the
                    // arguments before it are concrete, so the instance is
                    // the one the same type written out names.
                    var unsafe *fill = self._cxx_default_arg(r, unsafe &args, i)
                    if fill != &null {
                        args.push_back(fill)
                        continue
                    }

                    // `R<i32, E...>`: a pack argument is its expansion, so a
                    // bound pack splices its elements in, none included.
                    var unsafe *pg = dyn_cast<GenericParamType>(r->args[i])
                    if pg != &null && pg->is_pack {
                        var els = cxx::std::vector<unsafe *Type>()
                        if !self.pack_elems(
                            pg->owner,
                            pg->param_index,
                            unsafe &els,
                        ) {
                            return &null
                        }

                        for var k: usize = 0; k < els.size(); ++k {
                            if els[k]->is_dependent() {
                                dep = true
                            }

                            args.push_back(els[k])
                        }

                        continue
                    }

                    var unsafe *a = self.substitute(r->args[i])
                    if a == &null {
                        return &null
                    }

                    if a->is_dependent() {
                        dep = true
                    }

                    args.push_back(a)
                }

                var unsafe *primary = NameLookup::representative(
                    self.tu.pattern_of(r->decl),
                )

                // Seen through its enclosing instance: never a registry entry,
                // the enclosing instance's instantiation is the member's.
                if outer != &null {
                    return self.sc->types->record_in(
                        primary,
                        unsafe &args,
                        outer,
                    )
                }

                // An imported template over a member type still named as its
                // owner's current instantiation (the owner's parameters are
                // unbound here) has no clang spelling: stay the pattern, as
                // TypeResolve does for the written type.
                if MemberLookup::primary_is_imported(primary) {
                    for var i: usize = 0; i < args.size(); ++i {
                        if args[i]->in_generic_owner() {
                            dep = true
                        }
                    }
                }

                if dep || args.size() == 0 {
                    return self.sc->types->record(primary, unsafe &args)
                }

                var unsafe *e = self.sc->instances->instance_for(
                    primary,
                    unsafe &args,
                    self.sc->ctx->fid,
                    NameLookup::ctx_of(primary),
                )

                var unsafe *inst = if (e != &null) => (e->decl) else => primary
                return self.sc->types->record(inst, unsafe &args)
            } case TypeKind::TypeExpr {
                // A computed value (Compiler/Spec/Eval.md#value-nodes): its operands substituted,
                // then folded when they all became values (`N + 1` under
                // N := 3 is 4), so an instance's extent is the number.
                var unsafe *v = cast<TypeExpr>(t)
                if !v->is_value || v->is_exact() || v->vop == ValueOp::Str { // a string is a leaf.
                    return t
                }

                var ops = cxx::std::vector<unsafe *Type>()
                for var i: usize = 0; i < v->vops.size(); ++i {
                    var unsafe *o = self.substitute(v->vops[i])
                    if o == &null {
                        return &null
                    }

                    ops.push_back(o)
                }

                var ce = ConstEval(self.sc)
                return ce.value_node(
                    v->vop,
                    v->vtok,
                    v->vdecl,
                    unsafe &ops,
                    v->vty,
                )
            } case TypeKind::AssocType {
                // `T::Node` under T := C is C's Node: the instance fact,
                // computed from the conformer's declared alias (Compiler/Spec/Generics.md#decisions),
                // never by looking at a body.
                var unsafe *a = cast<AssocType>(t)
                var unsafe *b = a->base
                if b->is_dependent() {
                    b = self.substitute(b)
                }

                if b == &null {
                    return &null
                }

                var unsafe *i = a->iface
                if i->is_dependent() {
                    i = self.substitute(i)
                }

                if i == &null {
                    return &null
                }

                // A generic associated type's arguments substitute as a
                // record's do (`T::Map<K>` under K := i32).
                var args = cxx::std::vector<unsafe *Type>()
                var same = b == a->base && i == a->iface
                for var k: usize = 0; k < a->args.size(); ++k {
                    var unsafe *x = self.substitute(a->args[k])
                    if x == &null {
                        return &null
                    }

                    if x != a->args[k] {
                        same = false
                    }

                    args.push_back(x)
                }

                if same {
                    return t
                }

                return self.assoc_witness(b, i, a->assoc, unsafe &args)
            } default {
                return &null
            }
        }
    }

    /// The record nested type `d` belongs to, as the current bindings see
    /// it: its owner over the owner's own parameters, substituted (`L<K>`
    /// under K := i32 is the instance `L<i32>`; an owner that is itself
    /// nested recurses). Null when nothing changes, i.e. the owners'
    /// parameters are not bound here: `d` then stays the current
    /// instantiation's.
    priv fn _owner_through(self, d: unsafe *Decl) -> unsafe *Type {
        var unsafe *o = decl_type_owner(NameLookup::representative(d))
        if o == &null {
            return &null
        }

        o = NameLookup::representative(o)
        var gps = decl_generic_params(o)
        var own = cxx::std::vector<unsafe *Type>()
        for var i: usize = 0; i < gps.size(); ++i {
            if gps[i] == &null {
                return &null
            }

            own.push_back(
                self.sc->types->generic_param(o, i as u32, gps[i]->is_pack),
            )
        }

        var unsafe *ot = self.sc->types->record(o, unsafe &own)
        var unsafe *s  = self.substitute(ot)
        if s == &null || s == ot {
            return &null
        }

        return s
    }

    /// `own`: `I<T...>` over I's OWN parameters is Self too. That is what
    /// `Self` (and `self`) canonicalizes to in a GENERIC interface
    /// (TypeResolve::_self_record), so a member read through its receiver
    /// needs it; a caller comparing already-substituted signatures does not
    /// ask, because there the spelling is an instance like any other.
    fn replace_self(self,
                    t:     unsafe *Type,
                    iface: unsafe *Decl,
                    with:  unsafe *Type,
                    own:   bool = false) -> unsafe *Type {
        if t == &null || iface == &null || with == &null {
            return t
        }

        var unsafe *rep = NameLookup::representative(iface)
        match t->kind {
            case TypeKind::RecordType {
                var unsafe *r = cast<RecordType>(t)
                if NameLookup::representative(self.tu.pattern_of(r->decl)) == rep {
                    if r->args.size() == 0 {
                        return with
                    }

                    if own && self.own_args(r, rep) {
                        return with
                    }
                }

                var args    = cxx::std::vector<unsafe *Type>()
                var changed = false
                for var i: usize = 0; i < r->args.size(); ++i {
                    var unsafe *a = self.replace_self(
                        r->args[i],
                        iface,
                        with,
                        own,
                    )

                    if a != r->args[i] {
                        changed = true
                    }

                    args.push_back(a)
                }

                if !changed {
                    return t
                }

                // Concrete now (`(Self::Index, Self::Index)` read for a
                // conformer): the registry instance, as substitute() makes,
                // or it would not be the type the conformer spelled.
                var dep = false
                for var i: usize = 0; i < args.size(); ++i {
                    if args[i]->is_dependent() {
                        dep = true
                    }
                }

                if dep {
                    return self.sc->types->record(r->decl, unsafe &args)
                }

                var unsafe *primary = NameLookup::representative(
                    self.tu.pattern_of(r->decl),
                )

                var unsafe *e = self.sc->instances->instance_for(
                    primary,
                    unsafe &args,
                    self.sc->ctx->fid,
                    NameLookup::ctx_of(primary),
                )

                var unsafe *inst = if (e != &null) => (e->decl) else => primary
                return self.sc->types->record(inst, unsafe &args)
            } case TypeKind::PointerType {
                var unsafe *p = cast<PointerType>(t)
                var unsafe *i = self.replace_self(p->pointee, iface, with, own)
                return if (i == p->pointee) => (t) else => self.sc->types->pointer(i, p->is_unsafe)
            } case TypeKind::NullableType {
                var unsafe *nt = cast<NullableType>(t)
                var unsafe *i  = self.replace_self(nt->inner, iface, with, own)
                return if (i == nt->inner) => (t) else => self.sc->types->nullable(i)
            } case TypeKind::VectorType {
                var unsafe *vt = cast<VectorType>(t)
                var unsafe *i = self.replace_self(vt->element, iface, with, own)
                return if (i == vt->element) => (t) else => self.tu.vector_of(i)
            } case TypeKind::SetType {
                var unsafe *st = cast<SetType>(t)
                var unsafe *i = self.replace_self(st->element, iface, with, own)
                return if (i == st->element) => (t) else => self.tu.set_of(i)
            } case TypeKind::MapType {
                var unsafe *mt = cast<MapType>(t)
                var unsafe *k  = self.replace_self(mt->key, iface, with, own)
                var unsafe *v  = self.replace_self(mt->value, iface, with, own)
                if k == mt->key && v == mt->value {
                    return t
                }

                return self.tu.map_of(k, v)
            } case TypeKind::QualifiedType {
                var unsafe *q = cast<QualifiedType>(t)
                var unsafe *i = self.replace_self(q->inner, iface, with, own)
                return if (i == q->inner) => (t) else => self.sc->types->qualified(i, q->quals)
            } case TypeKind::FunctionPointerType {
                var unsafe *f      = cast<FunctionPointerType>(t)
                var        ps      = cxx::std::vector<unsafe *Type>()
                var        ms      = cxx::std::vector<ParamMode>()
                var        changed = false
                for var i: usize = 0; i < f->params.size(); ++i {
                    var unsafe *p = self.replace_self(
                        f->params[i],
                        iface,
                        with,
                        own,
                    )

                    if p != f->params[i] {
                        changed = true
                    }

                    ps.push_back(p)
                    ms.push_back(f->modes[i])
                }

                var r: unsafe *Type = &null
                if f->return_type != &null {
                    r = self.replace_self(f->return_type, iface, with, own)
                    if r != f->return_type {
                        changed = true
                    }
                }

                var pset = cxx::std::vector<unsafe *Type>()
                for var i: usize = 0; i < f->panic_set.size(); ++i {
                    pset.push_back(f->panic_set[i])
                }

                return if (!changed) => (t)
                       else => self.sc->types->func(
                           unsafe &ps,
                           unsafe &ms,
                           r,
                           f->canon_panics,
                           unsafe &pset,
                           f->is_raw,
                           f->call_conv,
                       )
            } case TypeKind::AssocType {
                // `Self::Node` read through a receiver: only the BASE is
                // Self (the interface instance stays the interface), and once
                // it is a conformer the type is that conformer's alias. A
                // conformer that supplies none leaves the requirement's
                // spelling: its conformance is what fails, and reports.
                var unsafe *a   = cast<AssocType>(t)
                var unsafe *b   = self.replace_self(a->base, iface, with, own)
                var        args = cxx::std::vector<unsafe *Type>()
                var        same = b == a->base
                for var k: usize = 0; k < a->args.size(); ++k {
                    var unsafe *x = self.replace_self(
                        a->args[k],
                        iface,
                        with,
                        own,
                    )

                    if x != a->args[k] {
                        same = false
                    }

                    args.push_back(x)
                }

                if same {
                    return t
                }

                var unsafe *w = self.assoc_witness(
                    b,
                    a->iface,
                    a->assoc,
                    unsafe &args,
                )

                return if (w != &null) => (w) else => t
            } default {
                return t
            }
        }
    }

    /// `r`'s arguments are exactly `rep`'s own parameters, in order: the
    /// type `rep`'s body denotes itself by, not an instance of it.
    fn own_args(self, r: unsafe *RecordType, rep: unsafe *Decl) -> bool {
        var gps = decl_generic_params(rep)
        if gps.size() != r->args.size() {
            return false
        }

        for var i: usize = 0; i < r->args.size(); ++i {
            var unsafe *g = dyn_cast<GenericParamType>(canon_unqual(r->args[i]))
            if g == &null || g->param_index != (i as u32) {
                return false
            }

            if NameLookup::representative(g->owner) != rep {
                return false
            }
        }

        return true
    }


    /// # associated types

    /// What associated type `assoc`, named through interface instance
    /// `iface`, IS for `x`. Still abstract (an AssocType) while `x`
    /// is (a generic parameter, another associated type, an interface's own
    /// Self). For a conformer: its own alias of that name (a member,
    /// inherited or added by an extension), read through its arguments;
    /// else, when it conforms EXPLICITLY, the requirement's default with
    /// Self := `x`. Structural conformance never takes a default
    /// (interfaces.md, Defaults). Null when `x` supplies neither:
    /// ConformanceChecking reports that, and a use reads as unknown.
    ///
    /// THE one rule. The conformance match (`-> Self::Node` against
    /// `-> i64`), a call result through a bound, and an instance's
    /// `T::Node := S` all come out of this function, so they cannot drift.
    fn assoc_witness(self,
                     x_in:  unsafe *Type,
                     iface: unsafe *Type,
                     assoc: unsafe *Decl,
                     args:  unsafe *cxx::std::vector<unsafe *Type> = &null) -> unsafe *Type {
        var unsafe *x = canon_unqual(x_in)
        if x == &null || iface == &null || assoc == &null {
            return &null
        }

        var unsafe *req = NameLookup::representative(assoc)
        var unsafe *xd  = self.tu.record_decl(x)
        var xpat: unsafe *Decl = if (xd != &null) => (NameLookup::representative(
                                     self.tu.pattern_of(xd),
                                 ))
                                 else => &null
        if isa<GenericParamType>(x)
            || isa<AssocType>(x)
            || xpat != &null && isa<InterfaceDecl>(xpat) {
            return self.assoc_type(x, iface, req, args)
        }

        var unsafe *td = dyn_cast<TypeAliasDecl>(req)
        // A generic associated type (`type <K> Map`) is supplied by a generic
        // alias of the same arity (`type <K> Map = Bag<K>`), read at `args`.
        // No arguments asks for the alias itself, over its own parameters:
        // what a conformance row records and a witness spells as a member
        // alias template.
        var arity: usize = 0
        if td != &null {
            arity = td->generic_params.size()
        }

        var nargs: usize = 0
        if args != &null {
            nargs = args->size()
        }

        var        nm    = self.tu.decl_name(req)
        var unsafe *imms = self.sc->ctx->get_imm_table()
        var        ml    = MemberLookup(self.sc)
        ml.index_extensions()
        var cands = cxx::std::vector<unsafe *Decl>()
        ml.lookup(
            x,
            DeclName::ident(imms->intern_ident_copy(nm)),
            unsafe &cands,
        )

        for var i: usize = 0; i < cands.size(); ++i {
            var unsafe *ta = dyn_cast<TypeAliasDecl>(cands[i])
            if ta == &null || ta->is_associated || ta->is_poisoned() {
                continue
            }

            if ta->generic_params.size() != arity { // not the requirement's shape: ConformanceChecking says so.
                continue
            }

            if ta->aliased == &null || ta->aliased->canonical == &null {
                continue
            }

            var unsafe *c = ta->aliased->canonical
            if c->is_dependent() {
                // `class <T> Box impl Graph { type Node = T }` reached as
                // Box<i32>: the alias through the instance's arguments, and
                // a generic one's own parameters through `args`.
                var s = Substitution(self.sc)
                if isa<RecordType>(x) {
                    s.bind_from_record(x)
                    s._bind_extension_args(ta, cast<RecordType>(x))
                }

                var unsafe *tr = NameLookup::representative(
                    unsafe (ta as unsafe *Decl),
                )

                for var k: usize = 0; k < nargs && k < arity; ++k {
                    s.bind(tr, k as u32, (*args)[k])
                }

                s.keep_unbound = nargs < arity
                var unsafe *r = s.substitute(c)
                if r != &null {
                    c = r
                }
            }

            return c
        }

        // The default: explicit conformance only.
        if td == &null {
            return &null
        }

        if !self.conforms_explicitly(x, iface, &ml) {
            return &null
        }

        var home: unsafe *Decl = &null
        if td->semantic_dc != &null {
            home = (td->semantic_dc)->owner_decl()
        }

        if home == &null {
            return &null
        }

        home = NameLookup::representative(home)
        // A derived interface the conformer declares may give the inherited
        // requirement its default (`interface D derives G { type Node = i64
        // }`); InterfaceComposition kept it on D's composed requirement.
        // Its `Self::...` are D's Self (or any interface between D and G).
        var homes: [unsafe *Decl]
        var d: unsafe *Type = self._derived_default(
            x,
            req,
            unsafe &ml,
            unsafe &homes,
        )

        if d == &null {
            if td->aliased == &null || td->aliased->canonical == &null {
                return &null
            }

            d = td->aliased->canonical
        }

        if !d->is_dependent() {
            return d
        }

        var s = Substitution(self.sc)
        // Self first, as _as_conformer does: in a generic interface Self is
        // `I<V>` over its own parameters, which the substitution below
        // would turn into an instance that no longer reads as Self.
        for var i: usize = 0; i < homes.size(); ++i {
            d = s.replace_self(d, homes[i], x, true)
        }

        d = s.replace_self(d, home, x, true)
        if d->is_dependent() {
            var unsafe *idecl = self.tu.record_decl(iface)
            if idecl != &null && NameLookup::representative(self.tu.pattern_of(idecl)) == home {
                s.bind_from_record(iface)
            }

            for var k: usize = 0; k < nargs && k < arity; ++k {
                s.bind(req, k as u32, (*args)[k])
            }

            s.keep_unbound = nargs < arity
            var unsafe *r = s.substitute(d)
            if r != &null {
                d = r
            }
        }

        return d
    }

    /// An alias a generic extension declares (`extend <I impl It> D<I> {
    /// type Item = I::Item }`) is written over the extension's parameters,
    /// not the record's: each one the extension's target names as a bare
    /// argument (`D<I>`) is `x`'s argument in that position.
    priv fn _bind_extension_args(self, ta: unsafe *TypeAliasDecl, x: unsafe *RecordType) {
        self.bind_extension_of(unsafe (ta as unsafe *Decl), x)
    }

    /// The parameters of the generic extension that declares `d`
    /// (`extend <T> Bag<T> { fn push(self, v: T) }`), each one the
    /// extension's target names as a bare argument bound to `x`'s argument
    /// in that position. Nothing when `d` is not an extension's member.
    fn bind_extension_of(self, d: unsafe *Decl, x: unsafe *RecordType) {
        if d == &null || x == &null {
            return
        }

        var unsafe *lex = d->lexical_dc
        if lex == &null || lex->dc_kind != DeclContextKind::Extension {
            return
        }

        var unsafe *ext = dyn_cast<ExtensionDecl>(lex->dc_owner)
        if ext == &null || ext->target == &null || ext->target->canonical == &null {
            return
        }

        var unsafe *tgt = dyn_cast<RecordType>(
            canon_unqual(ext->target->canonical),
        )

        if tgt == &null {
            return
        }

        for var i: usize = 0; i < tgt->args.size() && i < x->args.size(); ++i {
            var unsafe *g = dyn_cast<GenericParamType>(
                canon_unqual(tgt->args[i]),
            )

            if g == &null || g->is_pack {
                continue
            }

            self.bind(g->owner, g->param_index, x->args[i])
        }
    }

    /// THE way an associated type is formed in Sema: interned, and its bound
    /// cache (AssocType::bounds) filled when its requirement's clause is
    /// resolved. Every AssocType goes through here (T, substitution, the
    /// typers), so codegen can rely on the cache for one Sema reached.
    fn assoc_type(self,
                  base:  unsafe *Type,
                  iface: unsafe *Type,
                  req:   unsafe *Decl,
                  args:  unsafe *cxx::std::vector<unsafe *Type> = &null) -> unsafe *Type {
        var unsafe *t = self.sc->types->assoc(
            base,
            iface,
            NameLookup::representative(req),
            args,
        )

        if t != &null {
            self.bound_ifaces(t)
        }

        return t
    }

    /// # bounds of a dependent type

    /// The interfaces a value of dependent type `t` may be used through:
    /// a checked generic parameter's bounds (the bound table), or an
    /// associated type's own (`type Item impl Display`), read through what
    /// it was reached by. ONE rule for every dependent head, however deep:
    /// `T`, `T::Item`, `T::Map<K>`, `T::Item::Inner`: member lookup,
    /// statics, nested associated types, constructors, operators and the
    /// witness a call or a spelling goes through all read this.
    fn bound_ifaces(self, t: unsafe *Type) -> cxx::std::vector<unsafe *Type> {
        var unsafe *c = canon_unqual(t)
        if c == &null || !isa<AssocType>(c) {
            return self.tu.bound_ifaces(t)
        }

        // A clause in force (`requires J::Item impl Eq`) adds to the
        // declared bounds; it never enters set_assoc_bounds' build-wide
        // cache, since it holds in one body only.
        var out = self._declared_assoc_ifaces(cast<AssocType>(c))
        self.tu.append_clause_ifaces(c, &out)
        return out
    }

    /// bound_ifaces of associated type `a` from its declaration alone.
    priv fn _declared_assoc_ifaces(self, a: unsafe *AssocType) -> cxx::std::vector<unsafe *Type> {
        var out = cxx::std::vector<unsafe *Type>()
        if a->bounds_state == (BoundsState::Done as u8) {
            // Published by set_assoc_bounds after a release fence; the
            // canonical node is build-wide and other TUs' Semas fill it
            // from pool workers.
            cxx::std::atomic_thread_fence(cxx::std::memory_order_acquire)
            for var i: usize = 0; i < a->bounds.size(); ++i {
                out.push_back(a->bounds[i])
            }

            return out
        }

        // Being computed: a bound naming the associated type itself
        // (`type Item impl Pair<Self::Item>`) sees it with no bounds yet.
        // "Being computed" is this TU's own walk (SemaContext::assoc_busy),
        // never a mark on the shared node: another TU computing the same
        // `T::Item` at the same time must not read it as bound-less.
        var key = (a as usize as u64)
        if self.sc->assoc_busy.contains(key) {
            return out
        }

        var unsafe *ta = dyn_cast<TypeAliasDecl>(a->assoc)
        if ta == &null {
            return out
        }

        self.sc->assoc_busy.insert(key)
        var args = cxx::std::vector<unsafe *Type>()
        for var i: usize = 0; i < a->args.size(); ++i {
            args.push_back(a->args[i])
        }

        var ready = true
        out = self.clause_bounds(
            ta,
            a->base,
            a->iface,
            unsafe &args,
            unsafe &ready,
        )

        self.sc->assoc_busy.erase(key)
        // An unresolved clause (T reaching it before the interface's own
        // walk) is not cached: the next asker computes it again.
        if ready {
            self.sc->types->set_assoc_bounds(a, out)
        }

        return out
    }

    /// The scopes a dependent head `t`'s operators (and `op []`) are looked
    /// up in: its interface bounds (bound_ifaces above, a parameter's or an
    /// associated type's at any depth), then the bases a parameter's
    /// `derives` bounds name, as a member step through T reads both
    /// (ChainBinding's ParamBounds). A base's operator is an ordinary
    /// member; an interface's a requirement, called through the witness.
    /// Empty when `t` has neither.
    fn bound_scopes(self, t: unsafe *Type) -> cxx::std::vector<unsafe *Type> {
        var out = self.bound_ifaces(t)
        var bs  = self.tu.bound_bases(t)
        for var i: usize = 0; i < bs.size(); ++i {
            if isa<RecordType>(bs[i]) {
                out.push_back(bs[i])
            }
        }

        return out
    }

    /// Associated type `ta`'s `impl` bounds read for `base`: Self :=
    /// base (an interface's own spelling `I<V>` included), the declaring
    /// interface's parameters := `iface`'s arguments, `ta`'s own (a
    /// generic associated type's) := `args`. A bound naming Self or another
    /// associated type (`type Item impl Ord<Self::Key>`) is thereby
    /// `Ord<T::Key>` for `T::Item`, and `Ord<i64>` for a
    /// concrete conformer. `ready` is cleared when part of the clause is
    /// not resolved yet.
    fn clause_bounds(self,
                     ta:    unsafe *TypeAliasDecl,
                     base:  unsafe *Type,
                     iface: unsafe *Type,
                     args:  unsafe *cxx::std::vector<unsafe *Type>,
                     ready: unsafe *bool) -> cxx::std::vector<unsafe *Type> {
        var out = cxx::std::vector<unsafe *Type>()
        var cs  = cxx::std::vector<unsafe *ConstraintExpr>()
        self.tu.assoc_own_bounds(ta, &cs)
        if cs.size() == 0 {
            return out
        }

        var home: unsafe *Decl = &null
        if ta->semantic_dc != &null {
            home = (ta->semantic_dc)->owner_decl()
        }

        if home != &null {
            home = NameLookup::representative(home)
        }

        for var i: usize = 0; i < cs.size(); ++i {
            var unsafe *k = cs[i]
            if k->rhs == &null {
                continue
            }

            if k->rhs->canonical == &null {
                if !k->rhs->is_poisoned() {
                    *ready = false
                }

                continue
            }

            var unsafe *r = canon_unqual(k->rhs->canonical)
            if r->is_dependent() && home != &null {
                var s = Substitution(self.sc)
                s.keep_unbound = true
                r = canon_unqual(s.replace_self(r, home, base, true))
                var unsafe *idecl = self.tu.record_decl(iface)
                if idecl != &null && NameLookup::representative(self.tu.pattern_of(idecl)) == home {
                    s.bind_from_record(iface)
                }

                var unsafe *tr = NameLookup::representative(ta)
                for var j: usize = 0; args != &null && j < args->size(); ++j {
                    s.bind(tr, j as u32, (*args)[j])
                }

                var unsafe *r2 = s.substitute(r)
                if r2 != &null {
                    r = canon_unqual(r2)
                }
            }

            out.push_back(r)
        }

        return out
    }

    /// Bind every generic parameter `t` mentions to itself: a dependent
    /// receiver (`T`, `T::Item`) stands for itself in a callee's signature,
    /// which this call's deduction never binds.
    fn bind_identity(self, t: unsafe *Type) {
        var unsafe *c = canon_unqual(t)
        if c == &null {
            return
        }

        match c->kind {
            case TypeKind::GenericParamType {
                var unsafe *g = cast<GenericParamType>(c)
                if !g->is_pack && self.lookup(g->owner, g->param_index) == &null {
                    self.bind(g->owner, g->param_index, c)
                }
            } case TypeKind::AssocType {
                var unsafe *a = cast<AssocType>(c)
                self.bind_identity(a->base)
                self.bind_identity(a->iface)
                for var i: usize = 0; i < a->args.size(); ++i {
                    self.bind_identity(a->args[i])
                }
            } case TypeKind::RecordType {
                var unsafe *r = cast<RecordType>(c)
                for var i: usize = 0; i < r->args.size(); ++i {
                    self.bind_identity(r->args[i])
                }

                if r->outer != &null {
                    self.bind_identity(r->outer)
                }
            } case TypeKind::PointerType {
                self.bind_identity(cast<PointerType>(c)->pointee)
            } case TypeKind::NullableType {
                self.bind_identity(cast<NullableType>(c)->inner)
            } default {
                return
            }
        }
    }

    /// `X::name` (or `X::name<A...>`) on dependent head `t`: the associated
    /// type the first of `t`'s bounds that declares `name`, at that
    /// arity, gives; or null. Expression position's twin of
    /// TypeResolve::_assoc_through, which also reports the ambiguity of two
    /// bounds declaring it; this reads the same composed requirement lists.
    fn assoc_named(self,
                   t:          unsafe *Type,
                   const name: string,
                   args:       unsafe *cxx::std::vector<unsafe *Type>) -> unsafe *Type {
        var bs           = self.bound_ifaces(t)
        var nargs: usize = 0
        if args != &null {
            nargs = args->size()
        }

        for var i: usize = 0; i < bs.size(); ++i {
            var unsafe *d = self.tu.record_decl(bs[i])
            if d == &null {
                continue
            }

            var unsafe *idecl = dyn_cast<InterfaceDecl>(
                NameLookup::representative(self.tu.pattern_of(d)),
            )

            if idecl == &null || idecl->compose_state != (ComposeState::Done as u8) {
                continue
            }

            for var j: usize = 0; j < idecl->requirements.size(); ++j {
                var unsafe *r  = idecl->requirements.get(j)
                var unsafe *ta = dyn_cast<TypeAliasDecl>(r->decl)
                if ta == &null || ta->generic_params.size() != nargs {
                    continue
                }

                if self.tu.decl_name(unsafe (ta as unsafe *Decl)) != name {
                    continue
                }

                var unsafe *ai = self.declaring_iface_of(bs[i], r)
                if ai == &null {
                    return &null
                }

                return self.assoc_type(canon_unqual(t), ai, ta, args)
            }
        }

        return &null
    }

    /// The instance of composed requirement `r`'s DECLARING interface as
    /// bound `bound` sees it (TypeUtil::assoc_iface's normal form): the
    /// bound itself or a non-generic declarer directly; one inherited from
    /// a generic interface through the requirement's source, read at the
    /// bound's arguments (`IntSource` -> `Source<i32>`).
    fn declaring_iface_of(self, bound: unsafe *Type, r: unsafe *Requirement) -> unsafe *Type {
        var unsafe *ai = self.tu.assoc_iface(bound, r->decl)
        if ai != &null {
            return ai
        }

        if r->source == &null || r->source->canonical == &null {
            return &null
        }

        var unsafe *src = canon_unqual(r->source->canonical)
        if src->is_dependent() {
            var s = Substitution(self.sc)
            s.bind_own(bound)
            var unsafe *sb = s.substitute(src)
            if sb == &null {
                return &null
            }

            src = canon_unqual(sb)
        }

        return src
    }

    /// Some bound of dependent head `t` declares a constructor requirement
    /// taking `arity` arguments: what lets a generic body build a value of
    /// it (`T()`, `T::Node{}`; interfaces.md, Generic Bodies).
    fn bounds_construct(self, t: unsafe *Type, arity: usize) -> bool {
        var bs = self.bound_ifaces(t)
        for var i: usize = 0; i < bs.size(); ++i {
            var unsafe *d = self.tu.record_decl(bs[i])
            if d == &null {
                continue
            }

            var unsafe *idecl = dyn_cast<InterfaceDecl>(
                NameLookup::representative(self.tu.pattern_of(d)),
            )

            if idecl == &null {
                continue
            }

            var ms: [unsafe *FunctionDecl]
            if idecl->compose_state == (ComposeState::Done as u8) {
                for var j: usize = 0; j < idecl->requirements.size(); ++j {
                    var unsafe *m = dyn_cast<FunctionDecl>(
                        idecl->requirements.get(j)->decl,
                    )

                    if m != &null {
                        ms.push(m)
                    }
                }
            } else {
                for var j: usize = 0; j < idecl->methods.size(); ++j {
                    ms.push(idecl->methods[j])
                }
            }

            for var j: usize = 0; j < ms.size(); ++j {
                var unsafe *m = ms[j]
                if !decl_is_ctor_requirement(m) {
                    continue
                }

                var n: usize = 0
                for var k: usize = 0; k < m->params.size(); ++k {
                    if m->params[k] != &null && !m->params[k]->is_self {
                        n += 1
                    }
                }

                if n == arity {
                    return true
                }
            }
        }

        return false
    }

    /// The default an interface `x` EXPLICITLY declares gives requirement
    /// `req` when that interface is not req's own (a derived interface's
    /// `type Node = ...`, merged into its composed requirement), or null.
    /// `homes` receives that interface and every interface it derives, the
    /// Selfs the default may name. Two of x's interfaces giving DIFFERENT
    /// defaults is null too: which one applies would depend on the path
    /// (interfaces.md, "Associated types and inheritance"), so neither does,
    /// and the conformance fails with derived_defaults' reason.
    priv fn _derived_default(self,
                             x:     unsafe *Type,
                             req:   unsafe *Decl,
                             ml:    unsafe *MemberLookup,
                             homes: unsafe *[unsafe *Decl]) -> unsafe *Type {
        var tys   = cxx::std::vector<unsafe *Type>()
        var nodes = cxx::std::vector<unsafe *Type>()
        var ins   = cxx::std::vector<unsafe *Decl>()
        self.derived_defaults(x, req, ml, &tys, &nodes, &ins)
        if tys.size() != 1 {
            return &null
        }

        self._iface_closure(ins[0], homes, 0)
        return tys[0]
    }

    /// Every distinct default `x`'s declared interfaces give requirement
    /// `req` other than its own: the canonical into `tys`, the written
    /// default (for its range) into `nodes`, the interface into `ins`.
    /// Each is read for x (_read_derived_default), so two interfaces giving
    /// the same type over their own parameters (`A<i32>`'s `U`, `B<i32>`'s
    /// `V`) agree and `A<i32>`, `B<i64>` do not.
    fn derived_defaults(self,
                        x:            unsafe *Type,
                        req:          unsafe *Decl,
                        ml:           unsafe *MemberLookup,
                        @inout tys:   cxx::std::vector<unsafe *Type>,
                        @inout nodes: cxx::std::vector<unsafe *Type>,
                        @inout ins:   cxx::std::vector<unsafe *Decl>) {
        var        ifaces = cxx::std::vector<unsafe *Type>()
        var unsafe *xd    = self.tu.record_decl(x)
        if xd != &null {
            var unsafe *pat = NameLookup::representative(self.tu.pattern_of(xd))
            self._impl_list_into(pat, unsafe &ifaces)
            var unsafe *exts = ml->extensions_of_decl(pat)
            if exts != &null {
                for var i: usize = 0; i < exts->size(); ++i {
                    self._edges_into(&(*exts)[i]->implements, &ifaces)
                }
            }
        } else {
            var unsafe *texts = ml->extensions_of_type(canon_unqual(x))
            if texts != &null {
                for var i: usize = 0; i < texts->size(); ++i {
                    self._edges_into(&(*texts)[i]->implements, &ifaces)
                }
            }
        }

        var unsafe *rq = NameLookup::representative(req)
        var unsafe *td = dyn_cast<TypeAliasDecl>(req)
        for var i: usize = 0; i < ifaces.size(); ++i {
            var unsafe *idd = self.tu.record_decl(ifaces[i])
            var unsafe *id = if (idd != &null) => (dyn_cast<InterfaceDecl>(
                                 NameLookup::representative(
                                     self.tu.pattern_of(idd),
                                 ),
                             ))
                             else => &null
            if id == &null || id->compose_state != (ComposeState::Done as u8) {
                continue
            }

            for var j: usize = 0; j < id->requirements.size(); ++j {
                var unsafe *r = id->requirements.get(j)
                if NameLookup::representative(r->decl) != rq {
                    continue
                }

                if r->default_ty == &null || r->default_ty->canonical == &null {
                    continue
                }

                if td != &null && r->default_ty == td->aliased { // req's own default: the caller's.
                    continue
                }

                var unsafe *c = canon_unqual(r->default_ty->canonical)
                if c->is_dependent() {
                    c = self._read_derived_default(x, c, id, ifaces[i])
                }

                var seen = false
                for var k: usize = 0; k < tys.size(); ++k {
                    if (tys)[k] == c {
                        seen = true
                    }
                }

                if seen {
                    continue
                }

                tys.push_back(c)
                nodes.push_back(r->default_ty)
                ins.push_back(id)
            }
        }
    }

    /// Derived default `c`, written in interface `id`, as conformer `x`
    /// reads it through `edge`, the instance of `id` it declares. The
    /// default is over id's OWN parameters (`interface <U> Wrapped derives
    /// Source<U> { type Item = U }`), which the requirement's instance
    /// (`Source<i32>`) never binds; the edge (`Wrapped<N>`, read through
    /// x's arguments) does, its bases every interface between. Self first,
    /// as assoc_witness does: a generic interface's Self is `I<U>` over its
    /// own parameters, which the substitution would turn into an instance
    /// that no longer reads as Self.
    priv fn _read_derived_default(self,
                                  x:    unsafe *Type,
                                  c:    unsafe *Type,
                                  id:   unsafe *Decl,
                                  edge: unsafe *Type) -> unsafe *Type {
        var homes: [unsafe *Decl]
        self._iface_closure(id, unsafe &homes, 0)
        var        s  = Substitution(self.sc)
        var unsafe *d = c
        for var i: usize = 0; i < homes.size(); ++i {
            d = s.replace_self(d, homes[i], x, true)
        }

        if !d->is_dependent() {
            return canon_unqual(d)
        }

        var unsafe *e = edge
        if e->is_dependent() && isa<RecordType>(x) {
            var sx = Substitution(self.sc)
            sx.bind_own(x)
            sx.keep_unbound = true
            var unsafe *se = sx.substitute(e)
            if se != &null {
                e = canon_unqual(se)
            }
        }

        var sb = Substitution(self.sc)
        sb.bind_from_record(e)
        sb.keep_unbound = true // a generic associated type's own parameters: the caller's.
        var unsafe *r = sb.substitute(d)
        return if (r != &null) => (canon_unqual(r)) else => canon_unqual(d)
    }

    priv fn _impl_list_into(self, d: unsafe *Decl, out: unsafe *cxx::std::vector<unsafe *Type>) {
        var edges = decl_implements(d)
        self._edges_into(&edges, &*out)
    }

    priv fn _edges_into(self,
                        edges:      *FrozenList<InheritEdge>,
                        @inout out: cxx::std::vector<unsafe *Type>) {
        for var i: usize = 0; i < edges->size(); ++i {
            var unsafe *e = edges->get(i)
            if e == &null || e->base == &null || e->base->canonical == &null {
                continue
            }

            out.push_back(canon_unqual(e->base->canonical))
        }
    }

    /// `d` and every interface it derives, representatives, once each.
    priv fn _iface_closure(self, d: unsafe *Decl, out: unsafe *[unsafe *Decl], depth: u32) {
        if d == &null || depth > 32 {
            return
        }

        var unsafe *r = NameLookup::representative(d)
        for var i: usize = 0; i < out->size(); ++i {
            if (*out)[i] == r {
                return
            }
        }

        out->push(r)
        var unsafe *id = dyn_cast<InterfaceDecl>(r)
        if id == &null {
            return
        }

        for var i: usize = 0; i < id->derives_list.size(); ++i {
            var unsafe *e = id->derives_list.get(i)
            if e == &null || e->base == &null || e->base->canonical == &null {
                continue
            }

            var unsafe *bd = self.tu.record_decl(
                canon_unqual(e->base->canonical),
            )

            if bd != &null {
                self._iface_closure(self.tu.pattern_of(bd), out, depth + 1)
            }
        }
    }

    /// `x` declares that it conforms to `iface` (or to an interface
    /// deriving it): `impl` on its declaration, or an `extend x impl`. A
    /// conformance only found structurally at a use is not one.
    fn conforms_explicitly(self, x: unsafe *Type, iface: unsafe *Type, ml: *MemberLookup) -> bool {
        var unsafe *idecl = self.tu.record_decl(iface)
        if idecl == &null {
            return false
        }

        var unsafe *want = NameLookup::representative(self.tu.pattern_of(idecl))
        var unsafe *xd   = self.tu.record_decl(x)
        if xd != &null {
            if self._record_declares(x, want) {
                return true
            }

            var unsafe *pat = NameLookup::representative(self.tu.pattern_of(xd))
            var unsafe *exts = ml->extensions_of_decl(pat)
            if exts != &null {
                for var i: usize = 0; i < exts->size(); ++i {
                    if self._edges_reach(&(*exts)[i]->implements, want) {
                        return true
                    }
                }
            }

            return false
        }

        var unsafe *texts = ml->extensions_of_type(canon_unqual(x))
        if texts != &null {
            for var i: usize = 0; i < texts->size(); ++i {
                if self._edges_reach(&(*texts)[i]->implements, want) {
                    return true
                }
            }
        }

        return false
    }

    /// Record `x`'s own declaration (or its body's) lists `impl iface`, or
    /// an interface deriving it: every instance conforms, whatever its
    /// arguments.
    fn record_declares(self, x: unsafe *Type, iface: unsafe *Type) -> bool {
        var unsafe *want = self._iface_want(iface)
        return want != &null && self._record_declares(x, want)
    }

    /// Extension `ext` lists `impl iface`, or an interface deriving it.
    fn extension_declares(self, ext: unsafe *ExtensionDecl, iface: unsafe *Type) -> bool {
        var unsafe *want = self._iface_want(iface)
        return want != &null && ext != &null && self._edges_reach(&ext->implements, want)
    }

    priv fn _iface_want(self, iface: unsafe *Type) -> unsafe *Decl {
        var unsafe *idecl = self.tu.record_decl(iface)
        if idecl == &null {
            return &null
        }

        return NameLookup::representative(self.tu.pattern_of(idecl))
    }

    priv fn _record_declares(self, x: unsafe *Type, want: unsafe *Decl) -> bool {
        var unsafe *xd = self.tu.record_decl(x)
        if xd == &null {
            return false
        }

        var unsafe *pat = NameLookup::representative(self.tu.pattern_of(xd))
        if self._impl_list_reaches(pat, want) {
            return true
        }

        var unsafe *body = self.sc->record_body(x)
        return body != &null
            && NameLookup::representative(body) != pat
            && self._impl_list_reaches(NameLookup::representative(body), want)
    }

    priv fn _impl_list_reaches(self, d: unsafe *Decl, want: unsafe *Decl) -> bool {
        var edges = decl_implements(d)
        return self._edges_reach(&edges, want)
    }

    priv fn _edges_reach(self, edges: *FrozenList<InheritEdge>, want: unsafe *Decl) -> bool {
        for var i: usize = 0; i < edges->size(); ++i {
            var unsafe *e = edges->get(i)
            if e == &null || e->base == &null || e->base->canonical == &null {
                continue
            }

            if self._iface_reaches(canon_unqual(e->base->canonical), want, 0) {
                return true
            }
        }

        return false
    }

    /// Interface type `t` is `want` or derives it.
    priv fn _iface_reaches(self, t: unsafe *Type, want: unsafe *Decl, depth: u32) -> bool {
        if depth > 32 {
            return false
        }

        var unsafe *d = self.tu.record_decl(t)
        if d == &null {
            return false
        }

        var unsafe *id = dyn_cast<InterfaceDecl>(
            NameLookup::representative(self.tu.pattern_of(d)),
        )

        if id == &null {
            return false
        }

        if (id) == want {
            return true
        }

        for var i: usize = 0; i < id->derives_list.size(); ++i {
            var unsafe *e = id->derives_list.get(i)
            if e == &null || e->base == &null || e->base->canonical == &null {
                continue
            }

            if self._iface_reaches(
                canon_unqual(e->base->canonical),
                want,
                depth + 1,
            ) {
                return true
            }
        }

        return false
    }

    /// Member type `mt` as seen through receiver `recv` (`Foo<i32>`'s
    /// field `var x: T` reads as i32). Non-dependent members pass through.
    fn member_through(self, recv: unsafe *Type, mt: unsafe *Type) -> unsafe *Type {
        if mt == &null {
            return &null
        }

        if !mt->is_dependent() && !mt->in_generic_owner() {
            return mt
        }

        self.bind_from_record(recv)
        var unsafe *s = self.substitute(mt)
        return if (s != &null) => (s) else => mt
    }

    /// What `x->m` reads `m` from when `ty` (x's type, carrying the
    /// object's cv) is a record: the pointee of what its `op ->` returns,
    /// with `->` applied again while that result is itself a record
    /// ([over.ref]/2, [over.match.oper]/2: `x->m` is `(x.operator->())->m`).
    /// That is how a C++ iterator or smart pointer is read (`it->second`),
    /// and operator-overloading.md promises it for a Kairo `op ->`. Null
    /// when `ty` is no record or declares no `op ->`, which leaves the
    /// R027E "'->' requires a pointer" to the caller. A const receiver takes
    /// the `const self` overload where there is one.
    ///
    /// The pointee keeps its cv: a const iterator's `op ->` returns a
    /// pointer to const, and the member is then read from a const object.
    /// Callers peel it once they have read it.
    fn arrow_target(self, ty: unsafe *Type, ml: *MemberLookup) -> unsafe *Type {
        var unsafe *cur = ty
        for var hop: u32 = 0; hop < 8; ++hop {
            if cur == &null {
                return &null
            }

            var        want_const = (ml->object_quals(cur) & QUAL_CONST) != 0
            var unsafe *rec       = canon_unqual(ml->peel_ref(cur))
            if rec == &null || !isa<RecordType>(rec) {
                return &null
            }

            var cands = cxx::std::vector<unsafe *Decl>()
            ml->lookup(
                rec,
                DeclName::op_name(TokenKind::OpArrow),
                unsafe &cands,
            )

            var pick: unsafe *FunctionDecl = &null
            for var i: usize = 0; i < cands.size(); ++i {
                var unsafe *f = dyn_cast<FunctionDecl>(cands[i])
                if f == &null || f->return_type == &null || f->return_type->canonical == &null {
                    continue
                }

                if pick == &null {
                    pick = f
                }

                if f->is_const() == want_const {
                    pick = f
                    break
                }
            }

            if pick == &null {
                return &null
            }

            var unsafe *rt = self.member_through(
                rec,
                pick->return_type->canonical,
            )

            if rt == &null {
                return &null
            }

            var unsafe *pv = canon_unqual(ml->peel_ref(rt))
            if pv != &null && isa<PointerType>(pv) {
                return cast<PointerType>(pv)->pointee
            }

            cur = rt
        }

        return &null
    }

    /// # derived-to-base

    /// True when record type `derived` is `base` or reaches it through
    /// `derives` edges. Types, not decls: an instance's bases are its
    /// pattern's declared list READ THROUGH ITS ARGUMENTS, so `Const<i32>`
    /// of `class <T> Const derives Source<T>` reaches `Source<i32>` and not
    /// `Source<f64>`. Walked on decls, both would read as "Source", and the
    /// instance's own shell has no bases at all (never filled), so the
    /// upcast would be rejected outright.
    fn derives_from(self, derived: unsafe *Type, base: unsafe *Type) -> bool {
        var unsafe *d = canon_unqual(derived)
        var unsafe *b = canon_unqual(base)
        if d == &null || b == &null || (!isa<RecordType>(d)) || !isa<RecordType>(b) {
            return false
        }

        var seen = cxx::std::vector<unsafe *Type>()
        return self._derives_walk(d, b, unsafe &seen, 0)
    }

    /// One record: same entity and, for a pattern used dependently, the same
    /// arguments. An instance decl already IS its arguments.
    priv fn _same_record(self, a: unsafe *Type, b: unsafe *Type) -> bool {
        if a == b {
            return true
        }

        var unsafe *ra = cast<RecordType>(a)
        var unsafe *rb = cast<RecordType>(b)
        if NameLookup::representative(ra->decl) != NameLookup::representative(
            rb->decl,
        ) {
            return false
        }

        if ra->args.size() != rb->args.size() {
            return false
        }

        for var i: usize = 0; i < ra->args.size(); ++i {
            if canon_unqual(ra->args[i]) != canon_unqual(rb->args[i]) {
                return false
            }
        }

        return true
    }

    priv fn _derives_walk(self,
                          d:     unsafe *Type,
                          b:     unsafe *Type,
                          seen:  unsafe *cxx::std::vector<unsafe *Type>,
                          depth: u32) -> bool {
        if self._same_record(d, b) {
            return true
        }

        if depth > 64 {
            return false
        }

        for var i: usize = 0; i < seen->size(); ++i {
            if self._same_record((*seen)[i], d) {
                return false
            }
        }

        seen->push_back(d)
        // The decl whose list applies: a filled (imported) instance's own, an
        // explicit spec's own, else the selected partial's or the pattern's.
        var unsafe *body = self.sc->record_body(d)
        if body == &null {
            return false
        }

        var bases = self._bases_of(NameLookup::representative(body))
        for var i: usize = 0; i < bases.size(); ++i {
            var unsafe *c = self.base_through(d, bases.get(i))
            if c == &null {
                continue
            }

            if self._derives_walk(c, b, seen, depth + 1) {
                return true
            }
        }

        return false
    }

    /// Every base record of record type `d`, transitively, each read
    /// through the record it is a base of (as _derives_walk reads them),
    /// nearest first. For deduction from a derived argument
    /// ([temp.deduct.call]/4.3): `getline(basic_istream<C, T>&, ...)` with
    /// an ifstream finds `basic_istream<char, char_traits<char>>` here.
    fn base_records(self, d: unsafe *Type, @inout out: cxx::std::vector<unsafe *Type>) {
        var unsafe *start = canon_unqual(d)
        if start == &null || !isa<RecordType>(start) {
            return
        }

        var work = cxx::std::vector<unsafe *Type>()
        work.push_back(start)
        var at: usize = 0
        while at < work.size() && work.size() < 256 {
            var unsafe *cur = work[at]
            at += 1
            var unsafe *body = self.sc->record_body(cur)
            if body == &null {
                continue
            }

            var bases = self._bases_of(NameLookup::representative(body))
            for var i: usize = 0; i < bases.size(); ++i {
                var unsafe *c = self.base_through(cur, bases.get(i))
                if c == &null {
                    continue
                }

                var dup = false
                for var k: usize = 0; k < work.size(); ++k {
                    if self._same_record(work[k], c) {
                        dup = true
                        break
                    }
                }

                if dup {
                    continue
                }

                work.push_back(c)
                out.push_back(c)
            }
        }
    }

    /// The record edge `e` of record type `of` names, read through `of`'s
    /// own arguments: `Mixin<T>` on `class Seven<T>` is `Mixin<i32>` for
    /// `Seven<i32>`. The one hop of every walk over a record's bases
    /// (derives_from, base_records, bind_from_record); each hop takes fresh
    /// bindings, since a base is read through the record it is a base OF.
    /// A parameter nothing binds (a nested record's enclosing one) leaves
    /// the base as written, which still names the right entity. Null when
    /// the edge is unresolved or names no record.
    pub fn base_through(self, of: unsafe *Type, e: unsafe *InheritEdge) -> unsafe *Type {
        if e == &null || e->base == &null {
            return &null
        }

        var unsafe *c = canon_unqual(e->base->canonical)
        // A base that is `of`'s own type parameter: its argument, or the
        // class its bound names while the argument is itself a parameter.
        // The first of several bound classes; a walk that needs them all
        // asks TypeUtil::param_edge_bases.
        if c != &null && self.tu.param_edge(e) != &null {
            var pb = self.tu.param_edge_bases(of, e)
            return if (pb.size() > 0) => (pb[0]) else => &null
        }

        if c == &null || !isa<RecordType>(c) {
            return &null
        }

        if c->is_dependent() {
            var s = Substitution(self.sc)
            s.bind_own(of)
            var unsafe *sub = s.substitute(c)
            if sub != &null && isa<RecordType>(canon_unqual(sub)) {
                c = canon_unqual(sub)
            }
        }

        return c
    }

    priv fn _bases_of(self, d: unsafe *Decl) -> FrozenList<InheritEdge> {
        if isa<ClassDecl>(d) {
            return cast<ClassDecl>(d)->derives_list
        }

        if isa<InterfaceDecl>(d) {
            return cast<InterfaceDecl>(d)->derives_list
        }

        return create_empty_frozen_list<InheritEdge>()
    }
}
