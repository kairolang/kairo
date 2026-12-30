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

ffi "c++" import "Native/Types.hh"
ffi "c++" import "atomic"
ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "vector"
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::ASTSupport::{
    FrozenList,
    create_empty_frozen_list,
}
import AST::Context::SymbolTable::DeclName
import AST::DeclFacts::{
    decl_bases,
    decl_enclosing_extension,
    decl_extension_of,
    decl_extension_pattern,
    decl_fields,
    decl_generic_params,
    decl_implements,
    decl_is_ctor_requirement,
    decl_is_generic,
    decl_is_imported,
    decl_is_instance,
    decl_layout,
    decl_type_owner,
    enum_without_zero,
    field_has_init,
    no_value_to_assume,
    stores_default,
}
import AST::ExprFacts::init_fields
import AST::Kind::TypeKind::TypeKind
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    AssocType,
    BoundsState,
    LaneQueryType,
    LaneVectorType,
    QUAL_CONST,
    QualifiedType,
    RecordType,
    canon_quals,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    ComposeState,
    ExtensionDecl,
    FieldDecl,
    FnBodyKind,
    FunctionDecl,
    GenericParamDecl,
    InheritEdge,
    InterfaceDecl,
    Requirement,
    StorageClass,
    StructDecl,
    TypeAliasDecl,
    UnionDecl,
}
import AST::Node::Expressions::{
    CallExpr,
    ConstraintExpr,
}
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
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Sema::Check::ConstEval::ConstEval
import Sema::Check::ValueSlot::ValueSlot
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Sema::Type::LaneRules::{
    as_lane,
    lane_elem_of,
    lane_mask_of,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Support::Tuning::DERIVES_WALK_DEPTH_MAX
import Token::TokenKind::TokenKind

pub class DeducedBinding {
    pub var owner: *Decl? = null
    pub var index: u32    = 0
    pub var ty:    *Type? = null
    fn DeducedBinding(self) { }
}

/// `t` with every type `same` equates read as one type: `same` is
/// pairs (kept, replaced) as SemaContext::same_types holds them, and null
/// names that list itself. `t` when nothing applies.
pub fn unified_through(sc: *SemaContext?, t: *Type?, same: unsafe *[*Type]) -> *Type? {
    if t == &null || sc == &null || !t->is_dependent() {
        return t
    }

    var unsafe *facts = if (same != &null) => (same) else => unsafe &sc->same_types
    if facts->is_empty() {
        return t
    }

    var s = Substitution(sc)
    s.keep_unbound = true
    s.same         = facts
    var *cur? = t
    // A later equality may name what an earlier one kept.
    for var round = 0; round < 4; ++round {
        var *next? = s.substitute(cur)
        if next == &null || next == cur {
            break
        }

        cur = next
    }

    return cur
}

/// The parts of one value that stay unset: each a field path under the
/// value ("p", "inner.p"), the field it ends at, and why that field's type
/// has no default. Filled by Substitution::why_no_default_leaving_unset and
/// collect_unset; MoveCheck marks each path on the local it builds.
pub class UnsetParts {
    pub var paths:  [string]
    pub var fields: [*FieldDecl]
    pub var whys:   [string]
    /// The braces that leave the part unset only where the specialization
    /// declaring its field serves the instance; null for a part unset in the
    /// declaration the value was checked against.
    pub var by_spec: [*Expr?]

    fn UnsetParts(self) { }

    @move fn UnsetParts(self, other: Self) = default

    fn size(const self) -> usize {
        return self.paths.size()
    }

    fn add(self, const path: string, f: *FieldDecl, const why: string) {
        self.paths.push(path.copy())
        self.fields.push(f)
        self.whys.push(why.copy())
        self.by_spec.push(&null)
    }

    /// Back to its first `n` parts.
    fn cut(self, n: usize) {
        while self.paths.size() > n {
            self.paths.pop()
            self.fields.pop()
            self.whys.pop()
            self.by_spec.pop()
        }
    }
}

/// A declared constructor that building a value from nothing runs
pub class DefaultRun {
    pub var ctor: *FunctionDecl
    /// The field it builds, or null for a base or the value itself
    pub var field: *FieldDecl? = null
    /// It builds a base, as a base initializer does
    pub var is_base: bool = false
    /// The records it is run for, outermost first: the implicit or defaulted
    /// constructor of each, or braces that leave a part out, lead to it
    pub var via: [*Decl]

    pub fn DefaultRun(self, ctor: *FunctionDecl, field: *FieldDecl?, is_base: bool, via: [*Decl]) {
        self.ctor    = ctor
        self.field   = field
        self.is_base = is_base
        self.via     = via
    }
}

/// The code that building a value runs and no expression at the place
/// shows (Substitution::add_default_runs, add_brace_runs).
pub class DefaultRuns {
    /// The fields whose own initializer runs.
    pub var fields: [*FieldDecl]
    /// The constructors called.
    pub var ctors: [*FunctionDecl]
    /// Every declared constructor among them, a defaulted one too, which
    /// has no body to call
    pub var declared: [DefaultRun]
    /// The walk's own: DefaultRun::via of what it finds next
    pub var via: [*Decl]
    /// A C++ constructor that is not trivial runs, or the record nests too
    /// deep to follow.
    pub var unseen: bool = false
    /// A part whose default none of the rules here covers: a payload enum, a
    /// type parameter's type, a record with no body to read.
    pub var unknown: bool = false

    pub fn DefaultRuns(self) { }

    @move pub fn DefaultRuns(self, other: Self) = default
}

pub class Substitution {
    pub var sc:       *SemaContext     = unset_ptr<SemaContext>()
    pub var tu:       TypeUtil
    pub var bindings: [DeducedBinding]
    /// Type packs: one `ty == null` row OPENS a pack (owner, index): it is
    /// bound, possibly to nothing, and each later row with a type is one
    /// element, in argument order. A pack is one parameter with many types,
    /// which `bindings` (one type per parameter) cannot hold.
    pub var packs: [DeducedBinding]
    /// substitute() keeps a parameter it has no binding for instead of
    /// failing: for reading a declaration's type at SOME of its parameters
    /// (an associated type's bound at its interface's arguments, while the
    /// base it is read for is still the caller's `T`). Off for deduction,
    /// where an unbound callee parameter must stay a failure.
    pub var keep_unbound: bool = false
    /// Pairs (kept, replaced) of canonical unqualified types: substitute()
    /// answers `kept` for `replaced`, wherever it stands in a type. Null
    /// for every use but Conversion::unified.
    pub var same: unsafe *[*Type] = &null
    /// What the last why_no_default_leaving_unset / collect_unset found
    /// left unset.
    pub var unset: UnsetParts
    /// The walk lets a field whose type has no value to assume (bool, a
    /// mask, a safe pointer) stay unset, and records it in `unset` under
    /// `_unset_prefix`.
    priv var _leave_unset:  bool   = false
    priv var _unset_prefix: string = ""
    /// The walk is of a `const` field braces leave out, so a `const` field
    /// inside it is judged by _why_const_left_out too.
    priv var _const_left_out: bool = false
    /// The value is a global's or a `static`'s, whose fields no read is
    /// followed for: one a base leaves unset counts as having no default
    pub var is_global: bool = false

    fn Substitution(self) { }

    @move fn Substitution(self, other: Self) = default

    pub fn Substitution(self, sc: *SemaContext) {
        self.sc = sc
        self.tu = TypeUtil(sc)
    }

    fn lookup(self, owner: *Decl?, index: u32) -> *Type? {
        for var i: usize = 0; i < self.bindings.size(); ++i {
            var *b = &self.bindings[i]
            if b->owner == owner && b->index == index {
                return b->ty
            }
        }

        return &null
    }

    /// The imported primary of record `r` when argument `i` is the stand-in
    /// GenericArgs puts for one of its C++ defaults: the primary's own
    /// parameter `i`, and that parameter has a default (`_Allocator` in
    /// `vector<T, _Allocator>`). Null for any other argument, a
    /// non-defaulted own parameter (a Self-shaped record) included.
    fn cxx_default_slot(self, r: *RecordType, i: usize) -> *Decl? {
        if i >= r->args.size() {
            return &null
        }

        var *g? = dyn_cast_if_present<GenericParamType>(
            canon_unqual(r->args[i]),
        )

        if g == &null || g->is_pack || g->owner == &null {
            return &null
        }

        var *primary? = NameLookup::representative(self.tu.pattern_of(r->decl))

        if primary == &null
            || NameLookup::representative(g->owner) != primary
            || !MemberLookup::primary_is_imported(primary)
            || (g->param_index as usize) != i {
            return &null
        }

        var gps = decl_generic_params(primary)
        if i >= gps.size() || is_null_addr(gps[i]) || gps[i]->default_type == &null {
            return &null
        }

        return primary
    }

    /// Argument `i` of record `r` when it is the stand-in for a default
    /// of an imported primary (cxx_default_slot) and `placed`, the
    /// arguments before it already substituted, are all concrete: that
    /// default over them (`allocator<i32>` for `vector<i32, _Allocator>`).
    /// Null otherwise, and the argument is substituted as any other.
    priv fn _cxx_default_arg(self, r: *RecordType, placed: *[*Type], i: usize) -> *Type? {
        var *primary? = self.cxx_default_slot(r, i)
        if primary == &null || placed->size() != i {
            return &null
        }

        var gps  = decl_generic_params(primary)
        var *dc? = unwrap!(gps[i]->default_type)->canonical // cxx_default_slot: present
        if dc == &null {
            return &null
        }

        var sub = Substitution(self.sc)
        for var j: usize = 0; j < i; ++j {
            var *a = (*placed)[j]
            if is_null_addr(a) || a->is_dependent() || a->is_instantiation_dependent() {
                return &null
            }

            sub.bind(primary, j as u32, a)
        }

        var *out? = sub.substitute(dc)
        if out == &null || out->is_dependent() || out->is_instantiation_dependent() {
            return &null
        }

        return out
    }

    /// False on a conflicting rebind.
    fn bind(self, owner: *Decl?, index: u32, ty: *Type?) -> bool {
        if ty == &null {
            return false
        }

        var *prev? = self.lookup(owner, index)
        if prev != &null {
            // an opaque deduced once through a typedef and once from
            // clang's canonical type is one binding, not a conflict
            return prev == ty
                || self.sc->types->unaliased(prev, true) == self.sc->types->unaliased(
                    ty,
                    true,
                )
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
        self.bindings.push(b)
        return true
    }

    /// Bind `from`'s generic parameters to `to`'s, position by position,
    /// so substitute() reads a type written over `from`'s parameters as one
    /// over `to`'s: two same-shape generic declarations compared up to the
    /// names of their parameters (a generic `where` group, Compiler/Spec/Generics.md#where-groups-on-generic-functions).
    /// False when the lists differ in length or a position differs in kind
    /// (`: class` against none, a type against a value parameter). Value
    /// parameters are alpha-equal when their declared types are one
    /// canonical (`<eval N: usize>` against `<eval M: usize>`). A pack is
    /// not compared, so none is alpha-equal: a group's dispatcher would
    /// have to forward it as an expansion (WhereGuard::_pack_param).
    fn bind_alpha(self, to: *Decl, from: *Decl) -> bool {
        return self._bind_heads(to, from, false)
    }

    /// bind_alpha for two declarations of ONE generic function (a forward
    /// declaration and its definition, RedeclMerge). Each decl's
    /// parameters are keyed on the DECL ITSELF, not its representative: T
    /// built them before R linked anything, when every function was its own
    /// representative, and a chain linked since would point elsewhere. A
    /// pack aligns with a pack (`fn <...T> f(...T)` declares what
    /// `fn <...U> f(...xs: U) {}` defines). Bounds are not compared: a
    /// disagreement there is the caller's error, not a different entity.
    fn bind_redecl(self, to: *Decl, from: *Decl) -> bool {
        return self._bind_heads(to, from, true)
    }

    /// bind_alpha (`redecl` false) and bind_redecl (`redecl` true): the
    /// keying and whether packs align are the only differences.
    priv fn _bind_heads(self, to: *Decl, from: *Decl, redecl: bool) -> bool {
        var tp = decl_generic_params(to)
        var fp = decl_generic_params(from)
        if tp.size() == 0 || tp.size() != fp.size() {
            return false
        }

        var tk: *Decl? = to
        var fk: *Decl? = from
        if !redecl {
            tk = NameLookup::representative(to)
            fk = NameLookup::representative(from)
        }

        for var i: usize = 0; i < tp.size(); ++i {
            var *a = tp[i]
            var *b = fp[i]
            if is_null_addr(a) || is_null_addr(b) {
                return false
            }

            if a->is_pack != b->is_pack || (a->is_pack && !redecl) {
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

                var *va? = unwrap!(a->value_type)->canonical
                var *vb? = unwrap!(b->value_type)->canonical
                if va == &null || vb == &null || canon_unqual(va) != canon_unqual(vb) {
                    return false
                }
            }

            var *gp? = self.sc->types->generic_param(tk, i as u32, a->is_pack)
            if !self.bind(fk, i as u32, gp) {
                return false
            }

            // `R<T...>` substitutes a pack argument through its elements
            // (substitute's RecordType arm), not through `bindings`: one
            // element, `to`'s pack itself, reads it as `R<U...>`.
            if a->is_pack {
                self.push_pack(fk, i as u32, gp)
            }
        }

        return true
    }

    /// Open the type pack (owner, index): it is bound from here on, to the
    /// elements push_pack adds (none is an empty pack).
    fn open_pack(self, owner: *Decl?, index: u32) {
        if self.pack_open(owner, index) {
            return
        }

        var b = DeducedBinding()
        b.owner = owner
        b.index = index
        b.ty    = &null
        self.packs.push(b)
    }

    fn pack_open(self, owner: *Decl?, index: u32) -> bool {
        for var i: usize = 0; i < self.packs.size(); ++i {
            var *b = &self.packs[i]
            if b->owner == owner && b->index == index && b->ty == &null {
                return true
            }
        }

        return false
    }

    /// One more element of the open pack (owner, index).
    fn push_pack(self, owner: *Decl?, index: u32, ty: *Type?) {
        if ty == &null {
            return
        }

        self.open_pack(owner, index)
        var b = DeducedBinding()
        b.owner = owner
        b.index = index
        b.ty    = ty
        self.packs.push(b)
    }

    /// The elements of pack (owner, index), appended to `out` in order;
    /// false when the pack was never opened.
    fn pack_elems(self, owner: *Decl?, index: u32, out: *[*Type]) -> bool {
        if !self.pack_open(owner, index) {
            return false
        }

        for var i: usize = 0; i < self.packs.size(); ++i {
            var *b = &self.packs[i]
            if b->owner == owner && b->index == index && b->ty != &null {
                out->push(unwrap!(b->ty))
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
    pub fn bind_from_record(self, rec: *Type?) {
        self.bind_own(rec)
        self._bind_bases(rec, 0)
    }

    /// `rec`'s own parameters only (bind_from_record without the bases).
    fn bind_own(self, rec: *Type?) {
        var *d? = self.tu.record_decl(rec)
        if d == &null {
            return
        }

        var *pat? = NameLookup::representative(self.tu.pattern_of(d))
        var args  = self.tu.record_args(rec)
        var gps   = self.tu.generic_params_of(pat)
        for var i: usize = 0; i < args.size(); ++i {
            if i < gps.size() && !is_null_addr(gps[i]) && gps[i]->is_pack {
                // A record reached twice (a receiver, then its method's own
                // class) keeps the elements of the first, as bind() does.
                var held: [*Type]
                if !self.pack_elems(pat, gps[i]->index, &held) || held.size() == 0 {
                    self.open_pack(pat, gps[i]->index)
                    for var k: usize = i; k < args.size(); ++k {
                        self.push_pack(pat, gps[i]->index, args[k])
                    }
                }

                break
            }

            self.bind(pat, i as u32, args[i])
        }

        if args.size() < gps.size()
            && !is_null_addr(gps[args.size()])
            && gps[args.size()]->is_pack {
            self.open_pack(pat, gps[args.size()]->index) // `R<i32>` of `<T, ...E>`: E is empty.
        }

        // A member of a partial specialization is typed over the PARTIAL's
        // parameters, which the args above do not bind: `Store<*i32>` is
        // T := *i32 for the primary but P := i32 for `<P> Store<*P>`.
        var pargs: [*Type?]
        var *part?          = self.sc->record_partial(rec, &pargs)
        if part != &null {
            self.bind_partial(part, pargs)
        }

        // `L<i32>::P`: P's own members are typed over L's parameters, which
        // the enclosing instance binds (GH#91).
        var *ru? = dyn_cast_if_present<RecordType>(canon_unqual(rec))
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
                       owner:      *Decl,
                       gps:        FrozenList<*GenericParamDecl>,
                       const args: [*Type]) -> bool {
        var at: usize = 0
        for var i: usize = 0; i < gps.size(); ++i {
            var *gp = gps[i]
            if is_null_addr(gp) {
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

    /// An instance's arguments (InstanceEntry::args) bound to its pattern
    /// `prim`: an extension member's extension's parameters first, then
    /// `prim`'s own, each keyed by its representative. With `packs`, a pack
    /// parameter takes every argument left; without, it is bound to one
    /// argument like any other, for a caller that adds the pack row itself.
    pub fn bind_instance_args(self, prim: *Decl?, const args: [*Type], packs: bool) {
        var k:  usize = 0
        var *x?       = decl_extension_of(prim)
        if x != &null {
            var eps  = decl_generic_params(x)
            var *xr? = NameLookup::representative(x)
            for var i: usize = 0; i < eps.size() && k < args.size(); ++i {
                if !is_null_addr(eps[i]) {
                    self.bind(xr, eps[i]->index, args[k])
                }

                k += 1
            }
        }

        var gps  = decl_generic_params(prim)
        var *pr? = NameLookup::representative(prim)
        for var i: usize = 0; i < gps.size() && k < args.size(); ++i {
            var *gp = gps[i]
            if is_null_addr(gp) {
                k += 1
                continue
            }

            if packs && gp->is_pack {
                self.open_pack(pr, gp->index)
                while k < args.size() {
                    self.push_pack(pr, gp->index, args[k])
                    k += 1
                }

                break
            }

            self.bind(pr, gp->index, args[k])
            k += 1
        }
    }

    /// Partial specialization `part`'s parameters bound to `pargs`, what
    /// its pattern gave them at an instance (InstanceEntry::pattern_args:
    /// one type per parameter, a trailing pack as its elements). Nothing
    /// when one is missing.
    pub fn bind_partial(self, part: *Decl, const pargs: [*Type?]) {
        var args: [*Type]
        for var i: usize = 0; i < pargs.size(); ++i {
            var *a? = pargs[i]
            if a == &null {
                return
            }

            args.push(a)
        }

        self.bind_params(part, decl_generic_params(part), args)
    }

    /// Every generic base of record `rec`, read through `rec`'s arguments
    /// hop by hop (derives_from's walk), binds its pattern's parameters.
    priv fn _bind_bases(self, rec: *Type?, depth: u32) {
        if depth > 32 {
            return
        }

        var *r? = canon_unqual(rec)
        if r == &null || !isa<RecordType>(r) {
            return
        }

        var *body? = self.sc->record_body(r)
        if body == &null {
            return
        }

        var bases = self._bases_of(NameLookup::representative(body))
        for var i: usize = 0; i < bases.size(); ++i {
            var *c? = self.base_through(r, bases.get(i))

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

    /// Value `v` with a constructor or eval fn call in it run (ValueSlot::built).
    /// One that gives no value stays the call, which the instance check reports.
    priv fn _run_ctor(self, v: *Type) -> *Type {
        var *x? = ValueSlot(self.sc).built(v)
        return if (x != &null) => (unwrap!(x)) else => v
    }

    /// `t` with every bound generic param replaced. Null when a param is
    /// still unbound or a component is not canonical. A concrete record
    /// result goes through the registry so `Foo<i32>` is the instance decl.
    pub fn substitute(self, t: *Type?) -> *Type? {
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
                var *g  = cast<GenericParamType>(t)
                var *b? = self.lookup(g->owner, g->param_index)
                if b == &null && self.keep_unbound {
                    return t
                }

                return b // null = unbound, stays dependent for the caller to notice.
            } case TypeKind::PointerType {
                var *p? = self.substitute(cast<PointerType>(t)->pointee)
                if p == &null {
                    return &null
                }

                return self.sc->types->pointer(
                    p,
                    cast<PointerType>(t)->is_unsafe_ptr,
                )
            } case TypeKind::CXXLValueRefType {
                // An imported template's `const T&` / `T&` (std::max,
                // std::forward's result). Without these two arms the
                // default arm returned null, so the call typed as unknown
                // with no diagnostic, and a `var x = std::max(a, b)` reached
                // codegen with no type (I011W, then an EmitIR gate ICE on
                // the first member access through it).
                var *r? = self.substitute(cast<CXXLValueRefType>(t)->referee)

                if r == &null {
                    return &null
                }

                return self.sc->types->cxx_lref(r)
            } case TypeKind::CXXRValueRefType {
                var *r? = self.substitute(cast<CXXRValueRefType>(t)->referee)

                if r == &null {
                    return &null
                }

                return self.sc->types->cxx_rref(r)
            } case TypeKind::NullableType {
                var *i? = self.substitute(cast<NullableType>(t)->inner)
                if i == &null {
                    return &null
                }

                return self.sc->types->nullable(i)
            } case TypeKind::VectorType {
                var *e? = self.substitute(cast<VectorType>(t)->element)
                if e == &null {
                    return &null
                }

                // null when the lang item is unbound: a poisoned component,
                // which reads here as no-match, exactly like any other.
                return self.tu.vector_of(e)
            } case TypeKind::SetType {
                var *e? = self.substitute(cast<SetType>(t)->element)
                if e == &null {
                    return &null
                }

                return self.tu.set_of(e)
            } case TypeKind::MapType {
                var *k? = self.substitute(cast<MapType>(t)->key)
                var *v? = self.substitute(cast<MapType>(t)->value)
                if k == &null || v == &null {
                    return &null
                }

                return self.tu.map_of(k, v)
            } case TypeKind::FixedArrayType {
                var *a  = cast<FixedArrayType>(t)
                var *e? = self.substitute(a->element)
                if e == &null {
                    return &null
                }

                // `[T; N]` for a value parameter N: its value is the extent
                // (Compiler/Spec/Eval.md#generic-value-parameters); still a parameter, still dependent.
                if a->extent_param != &null {
                    var *x? = self.substitute(a->extent_param)
                    if x == &null {
                        return &null
                    }

                    // `[i32; twice(N)]` under N := 3 is `[i32; 6]`
                    x = self._run_ctor(unwrap!(x))
                    var *v? = dyn_cast<TypeExpr>(x)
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

                if a->runtime_extent { // the length is the object's, in every instance
                    return self.sc->types->runtime_array(e)
                }

                return self.sc->types->array(e, a->size_bits as u64)
            } case TypeKind::FunctionPointerType {
                var *f              = cast<FunctionPointerType>(t)
                var ps: [*Type]
                var ms: [ParamMode]
                for var i: usize = 0; i < f->params.size(); ++i {
                    var *p? = self.substitute(f->params[i])
                    if p == &null {
                        return &null
                    }

                    ps.push(p)
                    ms.push(f->modes[i]) // modes survive substitution unchanged.
                }

                var r: *Type? = null
                if f->return_type != &null {
                    r = self.substitute(f->return_type)
                    if r == &null {
                        return &null
                    }
                }

                // The effect survives substitution; a `fn` type whose set
                // names a generic parameter is gated (PanicEffectChecking),
                // so its set is concrete.
                var pset: [*Type]
                for var i: usize = 0; i < f->panic_set.size(); ++i {
                    pset.push(f->panic_set[i])
                }

                return self.sc->types->func(
                    &ps,
                    unsafe &ms,
                    r,
                    f->canon_panics,
                    unsafe &pset,
                    f->is_raw,
                    f->call_conv,
                    f->is_noexcept,
                )
            } case TypeKind::QualifiedType {
                var *q  = cast<QualifiedType>(t)
                var *i? = self.substitute(q->inner)
                if i == &null {
                    return &null
                }

                return self.sc->types->qualified(i, q->quals)
            } case TypeKind::RecordType {
                var *r      = cast<RecordType>(t)
                var *outer? = r->outer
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

                var args: [*Type]
                var dep           = false
                for var i: usize = 0; i < r->args.size(); ++i {
                    // A C++ default its primary's own param stands in for
                    // (GenericArgs: `vector<T>`'s `allocator<T>` while T is
                    // a generic's parameter) is the default again once the
                    // arguments before it are concrete, so the instance is
                    // the one the same type written out names.
                    var *fill? = self._cxx_default_arg(r, &args, i)
                    if fill != &null {
                        args.push(fill)
                        continue
                    }

                    // `R<i32, E...>`: a pack argument is its expansion, so a
                    // bound pack splices its elements in, none included. Which
                    // element a loop's `Seq<T>` holds nothing here says.
                    var *pg? = dyn_cast<GenericParamType>(r->args[i])
                    if pg != &null && pg->is_pack && pg->element_of == &null {
                        var els: [*Type]
                        if !self.pack_elems(pg->owner, pg->param_index, &els) {
                            return &null
                        }

                        for var k: usize = 0; k < els.size(); ++k {
                            if els[k]->is_dependent() {
                                dep = true
                            }

                            args.push(els[k])
                        }

                        continue
                    }

                    var *a? = self.substitute(r->args[i])
                    if a == &null {
                        // a default stand-in deduction left unbound (it is
                        // never deduced from) while the args before it are
                        // still dependent: it stays the stand-in, the
                        // instance's default once those are concrete
                        if self.cxx_default_slot(r, i) == &null {
                            return &null
                        }

                        args.push(r->args[i])
                        dep = true
                        continue
                    }

                    // `G<P(N, 2)>`, whose fields the arguments say now
                    if a->kind == TypeKind::TypeExpr {
                        a = self._run_ctor(unwrap!(a))
                    }

                    if a->is_dependent() {
                        dep = true
                    }

                    args.push(a)
                }

                var *primary? = NameLookup::representative(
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

                // A template over a member type still named as its owner's
                // current instantiation (the owner's parameters are unbound
                // here) stays the pattern, as TypeResolve does for the
                // written type (Type::is_open_arg).
                for var i: usize = 0; i < args.size(); ++i {
                    if args[i]->is_open_arg() {
                        dep = true
                    }
                }

                // An empty pack (`Alias<>` over `Seq<T...>`) is still the
                // registry instance, as TypeResolve forms the written `Seq<>`;
                // the pattern there would never convert to it.
                if dep || args.size() == 0 && !decl_is_generic(primary) {
                    return self.sc->types->record(primary, unsafe &args)
                }

                var *e? = self.sc->instances->instance_for(
                    primary,
                    unsafe &args,
                    self.sc->ctx->fid,
                    NameLookup::ctx_of(primary),
                )

                var *inst? = if (e != &null) => (e->decl) else => primary
                return self.sc->types->record(inst, unsafe &args)
            } case TypeKind::TypeExpr {
                // A computed value (Compiler/Spec/Eval.md#value-nodes): its operands substituted,
                // then folded when they all became values (`N + 1` under
                // N := 3 is 4), so an instance's extent is the number.
                var *v = cast<TypeExpr>(t)
                if !v->is_value || v->is_exact() || v->vbytes != &null { // a string and a float are leaves.
                    return t
                }

                var ops: [*Type]
                for var i: usize = 0; i < v->vops.size(); ++i {
                    var *o? = self.substitute(v->vops[i])
                    if o == &null {
                        return &null
                    }

                    // the operand of a call is written out as it is
                    ops.push(if (v->vop == ValueOp::List) => (self._run_ctor(unwrap!(o)))
                             else => unwrap!(o))
                }

                // A Call's record (`Box<T>::sz()`) is an instance's too.
                var *vt? = v->vty
                if vt != &null && unwrap!(vt)->is_dependent() {
                    vt = self.substitute(vt)
                    if vt == &null {
                        return &null
                    }
                }

                // `1.5` of a `<T, eval V: T>` slot, now that T is known
                // (ValueSlot::_later). One T cannot hold stays a cast, which
                // the backend refuses.
                // (Conformance::_value_args_ok reports it where the argument
                // is an instance's own).
                if v->vop == ValueOp::Cast && v->vtok == TokenKind::OpLBrace {
                    var *f? = ValueSlot(self.sc).fit(ops[0], vt, true)
                    if f != &null {
                        return f
                    }
                }

                if v->vop == ValueOp::Member || v->vop == ValueOp::Element {
                    return ValueSlot(self.sc).part(v, unsafe &ops)
                }

                // `N * 2` under N := 200 of a u8 is 144, also where the node
                // was built without its type (lane_index_node)
                if vt == &null && (v->vop == ValueOp::Unary || v->vop == ValueOp::Binary) {
                    vt = ValueSlot(self.sc).type_of(v, &self)
                }

                var ce = ConstEval(self.sc)
                return ce.value_node(
                    v->vop,
                    v->vtok,
                    v->vdecl,
                    unsafe &ops,
                    vt,
                    v->vmag,
                )
            } case TypeKind::LaneQueryType {
                // `__builtin_simd_lane<V>` under V := a lane vector or mask is
                // its lane type. Over any other type the query stays,
                // so the call that made the instance is still typed and the
                // instance is checked: its `requires` (SC300E) or the lane
                // forms of its body (a type-argument error, ExtentInstanceCheck).
                var *q  = cast<LaneQueryType>(t)
                var *b? = self.substitute(q->base)
                if b == &null {
                    return &null
                }

                var *v? = as_lane(b)
                if v == &null {
                    return self.sc->types->lane_query(b, q->is_mask)
                }

                return if (q->is_mask) => (lane_mask_of(self.sc, unwrap!(v))) else => lane_elem_of(self.sc, unwrap!(v))
            } case TypeKind::AssocType {
                // `T::Node` under T := C is C's Node: the instance fact,
                // computed from the conformer's declared alias (Compiler/Spec/Generics.md#decisions),
                // never by looking at a body.
                var *a  = cast<AssocType>(t)
                var *b? = a->base
                if unwrap!(b)->is_dependent() {
                    b = self.substitute(b)
                }

                if b == &null {
                    return &null
                }

                var *i? = a->iface
                if unwrap!(i)->is_dependent() {
                    i = self.substitute(i)
                }

                if i == &null {
                    return &null
                }

                // A generic associated type's arguments substitute as a
                // record's do (`T::Map<K>` under K := i32).
                var args: [*Type]
                var same          = b == a->base && i == a->iface
                for var k: usize = 0; k < a->args.size(); ++k {
                    var *x? = self.substitute(a->args[k])
                    if x == &null {
                        return &null
                    }

                    if x != a->args[k] {
                        same = false
                    }

                    args.push(x)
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
    priv fn _owner_through(self, d: *Decl?) -> *Type? {
        var *o? = decl_type_owner(NameLookup::representative(d))
        if o == &null {
            return &null
        }

        o = NameLookup::representative(o)
        var gps          = decl_generic_params(o)
        var own: [*Type]
        for var i: usize = 0; i < gps.size(); ++i {
            if is_null_addr(gps[i]) {
                return &null
            }

            own.push(
                unwrap!(self.sc->types->generic_param(o, i as u32, gps[i]->is_pack)),
            )
        }

        var *ot? = self.sc->types->record(o, unsafe &own)
        var *s?  = self.substitute(ot)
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
    fn replace_self(self, t: *Type?, iface: *Decl?, with: *Type?, own: bool = false) -> *Type? {
        if t == &null || iface == &null || with == &null {
            return t
        }

        var *rep? = NameLookup::representative(iface)
        match t->kind {
            case TypeKind::RecordType {
                var *r = cast<RecordType>(t)
                if NameLookup::representative(self.tu.pattern_of(r->decl)) == rep {
                    if r->args.size() == 0 {
                        return with
                    }

                    if own && self.own_args(r, rep) {
                        return with
                    }
                }

                var args:   [*Type]
                var changed         = false
                for var i: usize = 0; i < r->args.size(); ++i {
                    var *a? = self.replace_self(r->args[i], iface, with, own)

                    if a != r->args[i] {
                        changed = true
                    }

                    args.push(unwrap!(a))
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

                var *primary? = NameLookup::representative(
                    self.tu.pattern_of(r->decl),
                )

                var *e? = self.sc->instances->instance_for(
                    primary,
                    unsafe &args,
                    self.sc->ctx->fid,
                    NameLookup::ctx_of(primary),
                )

                var *inst? = if (e != &null) => (e->decl) else => primary
                return self.sc->types->record(inst, unsafe &args)
            } case TypeKind::PointerType {
                var *p  = cast<PointerType>(t)
                var *i? = self.replace_self(p->pointee, iface, with, own)
                return if (i == p->pointee) => (t)
                       else => self.sc->types->pointer(i, p->is_unsafe_ptr)
            } case TypeKind::NullableType {
                var *nt = cast<NullableType>(t)
                var *i? = self.replace_self(nt->inner, iface, with, own)
                return if (i == nt->inner) => (t) else => self.sc->types->nullable(i)
            } case TypeKind::VectorType {
                var *vt = cast<VectorType>(t)
                var *i? = self.replace_self(vt->element, iface, with, own)
                return if (i == vt->element) => (t) else => self.tu.vector_of(i)
            } case TypeKind::SetType {
                var *st = cast<SetType>(t)
                var *i? = self.replace_self(st->element, iface, with, own)
                return if (i == st->element) => (t) else => self.tu.set_of(i)
            } case TypeKind::MapType {
                var *mt = cast<MapType>(t)
                var *k? = self.replace_self(mt->key, iface, with, own)
                var *v? = self.replace_self(mt->value, iface, with, own)
                if k == mt->key && v == mt->value {
                    return t
                }

                return self.tu.map_of(k, v)
            } case TypeKind::QualifiedType {
                var *q  = cast<QualifiedType>(t)
                var *i? = self.replace_self(q->inner, iface, with, own)
                return if (i == q->inner) => (t) else => self.sc->types->qualified(i, q->quals)
            } case TypeKind::FunctionPointerType {
                var *f                  = cast<FunctionPointerType>(t)
                var ps:     [*Type]
                var ms:     [ParamMode]
                var changed             = false
                for var i: usize = 0; i < f->params.size(); ++i {
                    var *p? = self.replace_self(f->params[i], iface, with, own)

                    if p != f->params[i] {
                        changed = true
                    }

                    ps.push(unwrap!(p))
                    ms.push(f->modes[i])
                }

                var r: *Type? = null
                if f->return_type != &null {
                    r = self.replace_self(f->return_type, iface, with, own)
                    if r != f->return_type {
                        changed = true
                    }
                }

                var pset: [*Type]
                for var i: usize = 0; i < f->panic_set.size(); ++i {
                    pset.push(f->panic_set[i])
                }

                return if (!changed) => (t)
                       else => self.sc->types->func(
                           &ps,
                           unsafe &ms,
                           r,
                           f->canon_panics,
                           unsafe &pset,
                           f->is_raw,
                           f->call_conv,
                           f->is_noexcept,
                       )
            } case TypeKind::AssocType {
                // `Self::Node` read through a receiver: only the BASE is
                // Self (the interface instance stays the interface), and once
                // it is a conformer the type is that conformer's alias. A
                // conformer that supplies none leaves the requirement's
                // spelling: its conformance is what fails, and reports.
                var *a            = cast<AssocType>(t)
                var *b?           = self.replace_self(a->base, iface, with, own)
                var args: [*Type]
                var same          = b == a->base
                for var k: usize = 0; k < a->args.size(); ++k {
                    var *x? = self.replace_self(a->args[k], iface, with, own)

                    if x != a->args[k] {
                        same = false
                    }

                    args.push(unwrap!(x))
                }

                if same {
                    return t
                }

                var *w? = self.assoc_witness(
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
    fn own_args(self, r: *RecordType, rep: *Decl?) -> bool {
        var gps = decl_generic_params(rep)
        if gps.size() != r->args.size() {
            return false
        }

        for var i: usize = 0; i < r->args.size(); ++i {
            var *g? = dyn_cast_if_present<GenericParamType>(
                canon_unqual(r->args[i]),
            )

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
                     x_in:  *Type?,
                     iface: *Type?,
                     assoc: *Decl?,
                     args:  unsafe *[*Type] = &null) -> *Type? {
        var *x? = canon_unqual(x_in)
        if x == &null || iface == &null || assoc == &null {
            return &null
        }

        var *req? = NameLookup::representative(assoc)
        var *xd?  = self.tu.record_decl(x)
        var xpat: *Decl? = if (xd != &null) => (NameLookup::representative(
                               self.tu.pattern_of(xd),
                           ))
                           else => &null
        if isa<GenericParamType>(x)
            || isa<AssocType>(x)
            || xpat != &null && isa<InterfaceDecl>(xpat) {
            return self.assoc_type(x, iface, req, args)
        }

        var *td? = dyn_cast_if_present<TypeAliasDecl>(req)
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

        var nm     = self.tu.decl_name(req)
        var *imms? = self.sc->ctx->get_imm_table()
        var ml     = MemberLookup(self.sc)
        ml.index_extensions()
        var cands: [*Decl]
        ml.lookup(
            x,
            DeclName::ident(unwrap!(imms)->intern_ident_copy(nm)),
            &cands,
        )

        for var i: usize = 0; i < cands.size(); ++i {
            var *ta? = dyn_cast<TypeAliasDecl>(cands[i])
            if ta == &null || ta->is_associated || ta->is_poisoned() {
                continue
            }

            if ta->generic_params.size() != arity { // not the requirement's shape: ConformanceChecking says so.
                continue
            }

            if ta->aliased == &null || unwrap!(ta->aliased)->canonical == &null {
                continue
            }

            var *c? = unwrap!(ta->aliased)->canonical
            if unwrap!(c)->is_dependent() {
                // `class <T> Box impl Graph { type Node = T }` reached as
                // Box<i32>: the alias through the instance's arguments, and
                // a generic one's own parameters through `args`.
                var s = Substitution(self.sc)
                if isa<RecordType>(x) {
                    s.bind_from_record(x)
                    s._bind_extension_args(ta, cast<RecordType>(x))
                }

                var *tr? = NameLookup::representative(ta)

                for var k: usize = 0; k < nargs && k < arity; ++k {
                    s.bind(tr, k as u32, (*args)[k])
                }

                s.keep_unbound = nargs < arity
                var *r? = s.substitute(c)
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

        var home: *Decl? = null
        if td->semantic_dc != &null {
            home = (unwrap!(td->semantic_dc))->owner_decl()
        }

        if home == &null {
            return &null
        }

        home = NameLookup::representative(home)
        // A derived interface the conformer declares may give the inherited
        // requirement its default (`interface D derives G { type Node = i64
        // }`); InterfaceComposition kept it on D's composed requirement.
        // Its `Self::...` are D's Self (or any interface between D and G).
        var homes: [*Decl]
        var d:     *Type?  = self._derived_default(x, req, &ml, &homes)

        if d == &null {
            if td->aliased == &null || unwrap!(td->aliased)->canonical == &null {
                return &null
            }

            d = unwrap!(unwrap!(td->aliased)->canonical)
        }

        if !d->is_dependent() {
            return d
        }

        var s = Substitution(self.sc)
        // Self first, as _as_conformer does: in a generic interface Self is
        // `I<V>` over its own parameters, which the substitution below
        // would turn into an instance that no longer reads as Self.
        for var i: usize = 0; i < homes.size(); ++i {
            d = unwrap!(s.replace_self(d, homes[i], x, true))
        }

        d = unwrap!(s.replace_self(d, home, x, true))
        if d->is_dependent() {
            var *idecl? = self.tu.record_decl(iface)
            if idecl != &null && NameLookup::representative(self.tu.pattern_of(idecl)) == home {
                s.bind_from_record(iface)
            }

            for var k: usize = 0; k < nargs && k < arity; ++k {
                s.bind(req, k as u32, (*args)[k])
            }

            s.keep_unbound = nargs < arity
            var *r? = s.substitute(d)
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
    priv fn _bind_extension_args(self, ta: *TypeAliasDecl, x: *RecordType) {
        self.bind_extension_of(ta, x)
    }

    /// The parameters of the generic extension that declares `d`
    /// (`extend <T> Bag<T> { fn push(self, v: T) }`), each one the
    /// extension's target names as a bare argument bound to `x`'s argument
    /// in that position. Nothing when `d` is not an extension's member.
    fn bind_extension_of(self, d: *Decl?, x: *RecordType?) {
        if d == &null || x == &null {
            return
        }

        var *ext? = decl_enclosing_extension(d)
        if ext == &null || ext->target == &null || unwrap!(ext->target)->canonical == &null {
            return
        }

        var *tgt? = dyn_cast_if_present<RecordType>(
            canon_unqual(unwrap!(ext->target)->canonical),
        )

        if tgt == &null {
            return
        }

        for var i: usize = 0; i < tgt->args.size() && i < x->args.size(); ++i {
            var *g? = dyn_cast_if_present<GenericParamType>(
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
                  base:  *Type?,
                  iface: *Type,
                  req:   *Decl?,
                  args:  unsafe *[*Type] = &null) -> *Type? {
        var *rq?          = NameLookup::representative(req)
        var *ai?          = iface
        var kb:    *Type? = null
        var *kept?        = self._union_kept(base, rq, &kb)
        if kept != &null && kb != &null {
            rq = NameLookup::representative(kept->decl)
            ai = self.declaring_iface_of(unwrap!(kb), unwrap!(kept))
            if ai == &null {
                ai = iface
                rq = NameLookup::representative(req)
            }
        }

        var *t? = self.sc->types->assoc(base, ai, rq, args)
        if t != &null {
            self.bound_ifaces(t)
        }

        return t
    }

    /// `+` makes two `type N`s of one name one associated type
    /// (interfaces.md, Composing interfaces); the composed bound keeps the
    /// first and drops the other. So `Hash::hash(a: Self::Of)` called on a
    /// `W impl EqHash` names a `Hash::Of` the bound merged into `Eq::Of`:
    /// the requirement the bound kept, else null when some bound of `base`
    /// keeps `req` itself or none has one of its name; `bound` is the bound
    /// it is kept in. Only for a generic parameter: its bounds come off the
    /// bound table, so no associated type is formed while asking.
    priv fn _union_kept(self, base: *Type?, req: *Decl?, @inout bound: *Type?) -> *Requirement? {
        var *ta? = dyn_cast_if_present<TypeAliasDecl>(req)
        if base == &null || ta == &null || !isa_and_present<GenericParamType>(canon_unqual(base)) {
            return &null
        }

        var nm                   = self.tu.decl_name(ta)
        var bs                   = self.tu.bound_ifaces(base)
        var found: *Requirement? = null
        for var i: usize = 0; i < bs.size(); ++i {
            var *d? = self.tu.record_decl(bs[i])
            var *idecl? = if (d != &null) => (dyn_cast_if_present<InterfaceDecl>(
                              NameLookup::representative(self.tu.pattern_of(d)),
                          ))
                          else => &null
            if idecl == &null || idecl->compose_state != (ComposeState::Done as u8) {
                continue
            }

            for var j: usize = 0; j < idecl->requirements.size(); ++j {
                var *r   = idecl->requirements.get(j)
                var *rt? = dyn_cast<TypeAliasDecl>(r->decl)
                if rt == &null || rt->generic_params.size() != ta->generic_params.size() {
                    continue
                }

                if NameLookup::representative(r->decl) == req {
                    return &null
                }

                if found == &null && self.tu.decl_name(rt) == nm {
                    found = r
                    bound = bs[i]
                }
            }
        }

        return found
    }

    /// # bounds of a dependent type

    /// The interfaces a value of dependent type `t` may be used through:
    /// a checked generic parameter's bounds (the bound table), or an
    /// associated type's own (`type Item impl Display`), read through what
    /// it was reached by. ONE rule for every dependent head, however deep:
    /// `T`, `T::Item`, `T::Map<K>`, `T::Item::Inner`: member lookup,
    /// statics, nested associated types, constructors, operators and the
    /// witness a call or a spelling goes through all read this.
    fn bound_ifaces(self, t: *Type) -> [*Type] {
        var *c? = canon_unqual(t)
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
    priv fn _declared_assoc_ifaces(self, a: *AssocType) -> [*Type] {
        var out: [*Type]
        if a->bounds_state == (BoundsState::Done as u8) {
            // Published by set_assoc_bounds after a release fence; the
            // canonical node is build-wide and other TUs' Semas fill it
            // from pool workers.
            cxx::std::atomic_thread_fence(cxx::std::memory_order_acquire)
            for var i: usize = 0; i < a->bounds.size(); ++i {
                out.push(a->bounds[i])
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

        var *ta? = dyn_cast_if_present<TypeAliasDecl>(a->assoc)
        if ta == &null {
            return out
        }

        self.sc->assoc_busy.insert(key)
        var args: [*Type]
        for var i: usize = 0; i < a->args.size(); ++i {
            args.push(a->args[i])
        }

        var ready = true
        out = self.clause_bounds(ta, a->base, a->iface, &args, &ready)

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
    fn bound_scopes(self, t: *Type) -> [*Type] {
        var out = self.bound_ifaces(t)
        var bs  = self.tu.bound_bases(t)
        for var i: usize = 0; i < bs.size(); ++i {
            if isa<RecordType>(bs[i]) {
                out.push(bs[i])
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
                     ta:    *TypeAliasDecl,
                     base:  *Type?,
                     iface: *Type?,
                     args:  *[*Type],
                     ready: *bool) -> [*Type] {
        var out: [*Type]
        var cs:  [*ConstraintExpr]
        self.tu.assoc_own_bounds(ta, &cs)
        if cs.size() == 0 {
            return out
        }

        var home: *Decl? = null
        if ta->semantic_dc != &null {
            home = (unwrap!(ta->semantic_dc))->owner_decl()
        }

        if home != &null {
            home = NameLookup::representative(home)
        }

        for var i: usize = 0; i < cs.size(); ++i {
            var *k = cs[i]
            if is_null_addr(k->rhs) {
                continue
            }

            if k->rhs->canonical == &null {
                if !k->rhs->is_poisoned() {
                    *ready = false
                }

                continue
            }

            var *r? = canon_unqual(k->rhs->canonical)
            if unwrap!(r)->is_dependent() && home != &null {
                var s = Substitution(self.sc)
                s.keep_unbound = true
                r = canon_unqual(s.replace_self(r, home, base, true))
                var *idecl? = self.tu.record_decl(iface)
                if idecl != &null && NameLookup::representative(self.tu.pattern_of(idecl)) == home {
                    s.bind_from_record(iface)
                }

                var *tr? = NameLookup::representative(ta)
                for var j: usize = 0; !is_null_addr(args) && j < args->size(); ++j {
                    s.bind(tr, j as u32, (*args)[j])
                }

                var *r2? = s.substitute(r)
                if r2 != &null {
                    r = canon_unqual(r2)
                }
            }

            out.push(unwrap!(r))
        }

        return out
    }

    /// Bind every generic parameter `t` mentions to itself: a dependent
    /// receiver (`T`, `T::Item`) stands for itself in a callee's signature,
    /// which this call's deduction never binds.
    fn bind_identity(self, t: *Type?) {
        var *c? = canon_unqual(t)
        if c == &null {
            return
        }

        match c->kind {
            case TypeKind::GenericParamType {
                var *g = cast<GenericParamType>(c)
                if !g->is_pack && self.lookup(g->owner, g->param_index) == &null {
                    self.bind(g->owner, g->param_index, c)
                }
            } case TypeKind::AssocType {
                var *a = cast<AssocType>(c)
                self.bind_identity(a->base)
                self.bind_identity(a->iface)
                for var i: usize = 0; i < a->args.size(); ++i {
                    self.bind_identity(a->args[i])
                }
            } case TypeKind::RecordType {
                var *r = cast<RecordType>(c)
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
    fn assoc_named(self, t: *Type, const name: string, args: unsafe *[*Type]) -> *Type? {
        var bs           = self.bound_ifaces(t)
        var nargs: usize = 0
        if args != &null {
            nargs = args->size()
        }

        for var i: usize = 0; i < bs.size(); ++i {
            var *d? = self.tu.record_decl(bs[i])
            if d == &null {
                continue
            }

            var *idecl? = dyn_cast_if_present<InterfaceDecl>(
                NameLookup::representative(self.tu.pattern_of(d)),
            )

            if idecl == &null || idecl->compose_state != (ComposeState::Done as u8) {
                continue
            }

            for var j: usize = 0; j < idecl->requirements.size(); ++j {
                var *r   = idecl->requirements.get(j)
                var *ta? = dyn_cast<TypeAliasDecl>(r->decl)
                if ta == &null || ta->generic_params.size() != nargs {
                    continue
                }

                if self.tu.decl_name(ta) != name {
                    continue
                }

                var *ai? = self.declaring_iface_of(bs[i], r)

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
    fn declaring_iface_of(self, bound: *Type, r: *Requirement) -> *Type? {
        var *ai? = self.tu.assoc_iface(bound, r->decl)
        if ai != &null {
            return ai
        }

        if is_null_addr(r->source) || r->source->canonical == &null {
            return &null
        }

        var *src? = canon_unqual(r->source->canonical)
        if unwrap!(src)->is_dependent() {
            var s = Substitution(self.sc)
            s.bind_own(bound)
            var *sb? = s.substitute(src)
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
    fn bounds_construct(self, t: *Type, arity: usize) -> bool {
        return self.bound_ctor_requirements(t, arity).size() > 0
    }

    /// The constructor requirements of `arity` arguments (`usize::MAX`: of
    /// any count) that the bounds of dependent head `t` declare. A body's
    /// `t(args)` is a call of them, Self as `t` (CallTyping::_param_ctor_call).
    fn bound_ctor_requirements(self, t: *Type, arity: usize) -> [*Decl] {
        var out: [*Decl]
        var bs           = self.bound_ifaces(t)
        for var i: usize = 0; i < bs.size(); ++i {
            var *d? = self.tu.record_decl(bs[i])
            if d == &null {
                continue
            }

            var *idecl? = dyn_cast_if_present<InterfaceDecl>(
                NameLookup::representative(self.tu.pattern_of(d)),
            )

            if idecl == &null {
                continue
            }

            var ms: [*FunctionDecl]
            if idecl->compose_state == (ComposeState::Done as u8) {
                for var j: usize = 0; j < idecl->requirements.size(); ++j {
                    var *m? = dyn_cast<FunctionDecl>(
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
                var *m = ms[j]
                if !decl_is_ctor_requirement(m) {
                    continue
                }

                var n: usize = 0
                for var k: usize = 0; k < m->params.size(); ++k {
                    if !is_null_addr(m->params[k]) && !m->params[k]->is_self {
                        n += 1
                    }
                }

                if arity == usize::MAX || n == arity {
                    out.push(m)
                }
            }
        }

        return out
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
                             x:     *Type,
                             req:   *Decl?,
                             ml:    *MemberLookup,
                             homes: *[*Decl]) -> *Type? {
        var tys:   [*Type]
        var nodes: [*Type]
        var ins:   [*Decl]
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
                        x:            *Type,
                        req:          *Decl?,
                        ml:           *MemberLookup,
                        @inout tys:   [*Type],
                        @inout nodes: [*Type],
                        @inout ins:   [*Decl]) {
        var ifaces: [*Type]
        var *xd?            = self.tu.record_decl(x)
        if xd != &null {
            var *pat? = NameLookup::representative(self.tu.pattern_of(xd))
            self._impl_list_into(pat, &ifaces)
            var unsafe *exts = ml->extensions_of_decl(
                NameLookup::representative(decl_extension_pattern(xd)),
            )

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

        var *rq? = NameLookup::representative(req)
        var *td? = dyn_cast_if_present<TypeAliasDecl>(req)
        for var i: usize = 0; i < ifaces.size(); ++i {
            var *idd? = self.tu.record_decl(ifaces[i])
            var *id? = if (idd != &null) => (dyn_cast_if_present<InterfaceDecl>(
                           NameLookup::representative(self.tu.pattern_of(idd)),
                       ))
                       else => &null
            if id == &null || id->compose_state != (ComposeState::Done as u8) {
                continue
            }

            for var j: usize = 0; j < id->requirements.size(); ++j {
                var *r = id->requirements.get(j)
                if NameLookup::representative(r->decl) != rq {
                    continue
                }

                if r->default_ty == &null || unwrap!(r->default_ty)->canonical == &null {
                    continue
                }

                if td != &null && r->default_ty == td->aliased { // req's own default: the caller's.
                    continue
                }

                var *c? = canon_unqual(unwrap!(r->default_ty)->canonical)
                if unwrap!(c)->is_dependent() {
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

                tys.push(unwrap!(c))
                nodes.push(unwrap!(r->default_ty))
                ins.push(id)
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
    priv fn _read_derived_default(self, x: *Type, c: *Type?, id: *Decl, edge: *Type) -> *Type? {
        var homes: [*Decl]
        self._iface_closure(id, &homes, 0)
        var s   = Substitution(self.sc)
        var *d? = c
        for var i: usize = 0; i < homes.size(); ++i {
            d = unwrap!(s.replace_self(d, homes[i], x, true))
        }

        if !unwrap!(d)->is_dependent() {
            return canon_unqual(d)
        }

        var *e = edge
        if e->is_dependent() && isa<RecordType>(x) {
            var sx = Substitution(self.sc)
            sx.bind_own(x)
            sx.keep_unbound = true
            var *se? = sx.substitute(e)
            if se != &null {
                e = unwrap!(canon_unqual(se))
            }
        }

        var sb = Substitution(self.sc)
        sb.bind_from_record(e)
        sb.keep_unbound = true // a generic associated type's own parameters: the caller's.
        var *r? = sb.substitute(d)
        return if (r != &null) => (canon_unqual(r)) else => canon_unqual(d)
    }

    priv fn _impl_list_into(self, d: *Decl?, out: *[*Type]) {
        var edges = decl_implements(d)
        self._edges_into(&edges, &*out)
    }

    priv fn _edges_into(self, edges: *FrozenList<InheritEdge>, @inout out: [*Type]) {
        for var i: usize = 0; i < edges->size(); ++i {
            var *e = edges->get(i)
            if is_null_addr(e) || is_null_addr(e->base) || e->base->canonical == &null {
                continue
            }

            out.push(unwrap!(canon_unqual(e->base->canonical)))
        }
    }

    /// `d` and every interface it derives, representatives, once each.
    priv fn _iface_closure(self, d: *Decl?, out: *[*Decl], depth: u32) {
        if d == &null || depth > 32 {
            return
        }

        var *r? = NameLookup::representative(d)
        for var i: usize = 0; i < out->size(); ++i {
            if (*out)[i] == r {
                return
            }
        }

        out->push(unwrap!(r))
        var *id? = dyn_cast_if_present<InterfaceDecl>(r)
        if id == &null {
            return
        }

        for var i: usize = 0; i < id->derives_list.size(); ++i {
            var *e = id->derives_list.get(i)
            if is_null_addr(e) || is_null_addr(e->base) || e->base->canonical == &null {
                continue
            }

            var *bd? = self.tu.record_decl(canon_unqual(e->base->canonical))

            if bd != &null {
                self._iface_closure(self.tu.pattern_of(bd), out, depth + 1)
            }
        }
    }

    /// `x` declares that it conforms to `iface` (or to an interface
    /// deriving it): `impl` on its declaration, or an `extend x impl`. A
    /// conformance only found structurally at a use is not one.
    fn conforms_explicitly(self, x: *Type, iface: *Type, ml: *MemberLookup) -> bool {
        var *idecl? = self.tu.record_decl(iface)
        if idecl == &null {
            return false
        }

        var *want? = NameLookup::representative(self.tu.pattern_of(idecl))
        var *xd?   = self.tu.record_decl(x)
        if xd != &null {
            if self._record_declares(x, want) {
                return true
            }

            var unsafe *exts = ml->extensions_of_decl(
                NameLookup::representative(decl_extension_pattern(xd)),
            )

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
    fn record_declares(self, x: *Type?, iface: *Type?) -> bool {
        var *want? = self._iface_want(iface)
        return want != &null && self._record_declares(x, want)
    }

    /// Extension `ext` lists `impl iface`, or an interface deriving it.
    fn extension_declares(self, ext: *ExtensionDecl?, iface: *Type?) -> bool {
        var *want? = self._iface_want(iface)
        return want != &null && ext != &null && self._edges_reach(&ext->implements, want)
    }

    priv fn _iface_want(self, iface: *Type?) -> *Decl? {
        var *idecl? = self.tu.record_decl(iface)
        if idecl == &null {
            return &null
        }

        return NameLookup::representative(self.tu.pattern_of(idecl))
    }

    priv fn _record_declares(self, x: *Type?, want: *Decl?) -> bool {
        var *xd? = self.tu.record_decl(x)
        if xd == &null {
            return false
        }

        var *pat? = NameLookup::representative(self.tu.pattern_of(xd))
        if self._impl_list_reaches(pat, want) {
            return true
        }

        var *body? = self.sc->record_body(x)
        return body != &null
            && NameLookup::representative(body) != pat
            && self._impl_list_reaches(NameLookup::representative(body), want)
    }

    priv fn _impl_list_reaches(self, d: *Decl?, want: *Decl?) -> bool {
        var edges = decl_implements(d)
        return self._edges_reach(&edges, want)
    }

    priv fn _edges_reach(self, edges: *FrozenList<InheritEdge>, want: *Decl?) -> bool {
        for var i: usize = 0; i < edges->size(); ++i {
            var *e = edges->get(i)
            if is_null_addr(e) || is_null_addr(e->base) || e->base->canonical == &null {
                continue
            }

            if self.iface_reaches(canon_unqual(e->base->canonical), want, 0) {
                return true
            }
        }

        return false
    }

    /// Interface type `t` is `want` or derives it.
    fn iface_reaches(self, t: *Type?, want: *Decl?, depth: u32) -> bool {
        if depth > 32 {
            return false
        }

        var *d? = self.tu.record_decl(t)
        if d == &null {
            return false
        }

        var id: *InterfaceDecl? = dyn_cast_if_present<InterfaceDecl>(
            NameLookup::representative(self.tu.pattern_of(d)),
        )

        if id == &null {
            return false
        }

        if unwrap!(id) == want {
            return true
        }

        for var i: usize = 0; i < id->derives_list.size(); ++i {
            var *e = id->derives_list.get(i)
            if is_null_addr(e) || is_null_addr(e->base) || e->base->canonical == &null {
                continue
            }

            if self.iface_reaches(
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
    fn member_through(self, recv: *Type?, mt: *Type?) -> *Type? {
        if mt == &null {
            return &null
        }

        if !mt->is_dependent() && !mt->in_generic_owner() {
            return mt
        }

        self.bind_from_record(recv)
        var *s? = self.substitute(mt)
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
    fn arrow_target(self, ty: *Type?, ml: *MemberLookup) -> *Type? {
        var *cur? = ty
        for var hop: u32 = 0; hop < 8; ++hop {
            if cur == &null {
                return &null
            }

            var want_const = (ml->object_quals(cur) & QUAL_CONST) != 0
            var *rec?      = canon_unqual(ml->peel_ref(cur))
            if rec == &null || !isa<RecordType>(rec) {
                return &null
            }

            var cands: [*Decl]
            ml->lookup(rec, DeclName::op_name(TokenKind::OpArrow), &cands)

            var pick: *FunctionDecl? = null
            for var i: usize = 0; i < cands.size(); ++i {
                var *f? = dyn_cast<FunctionDecl>(cands[i])
                if f == &null || f->return_type == &null || unwrap!(f->return_type)->canonical == &null {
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

            var *rt? = self.member_through(
                rec,
                unwrap!(pick->return_type)->canonical,
            )

            if rt == &null {
                return &null
            }

            var *pv? = canon_unqual(ml->peel_ref(rt))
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
    fn derives_from(self, derived: *Type?, base: *Type?) -> bool {
        var *d? = canon_unqual(derived)
        var *b? = canon_unqual(base)
        if d == &null || b == &null || (!isa<RecordType>(d)) || !isa<RecordType>(b) {
            return false
        }

        var seen: [*Type]
        return self._derives_walk(d, b, &seen, 0)
    }

    /// True when `param` is a bare generic parameter one of whose `derives`
    /// bounds is record `base` or reaches it. Every instance's argument is
    /// checked against the bound (SC156E), so inside the body a `*T` is a
    /// pointer to a `base` as a `*Derived` is. derives_from stays records
    /// only: its callers decide instance facts, where a parameter has none.
    fn bound_derives_from(self, param: *Type?, base: *Type?) -> bool {
        var *p? = canon_unqual(param)
        if p == &null || base == &null || !isa<GenericParamType>(p) {
            return false
        }

        var bs: [*Type] = self.tu.bound_bases(unwrap!(p))
        for var i: usize = 0; i < bs.size(); ++i {
            if self.derives_from(bs[i], base) {
                return true
            }
        }

        return false
    }

    /// One record: same entity and, for a pattern used dependently, the same
    /// arguments. An instance decl already IS its arguments.
    priv fn _same_record(self, a: *Type, b: *Type) -> bool {
        if a == b {
            return true
        }

        var *ra = cast<RecordType>(a)
        var *rb = cast<RecordType>(b)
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

    priv fn _derives_walk(self, d: *Type, b: *Type, seen: *[*Type], depth: u32) -> bool {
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

        seen->push(d)
        // The decl whose list applies: a filled (imported) instance's own, an
        // explicit spec's own, else the selected partial's or the pattern's.
        var *body? = self.sc->record_body(d)
        if body == &null {
            return false
        }

        var bases = self._bases_of(NameLookup::representative(body))
        for var i: usize = 0; i < bases.size(); ++i {
            var *c? = self.base_through(d, bases.get(i))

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
    fn base_records(self, d: *Type, @inout out: [*Type]) {
        var *start? = canon_unqual(d)
        if start == &null || !isa<RecordType>(start) {
            return
        }

        var work = llvm::SmallVector<*Type, 2>()
        work.push_back(unwrap!(start))
        var at: usize = 0
        while at < work.size() && work.size() < 256 {
            var *cur = work[at]
            at += 1
            var bases = self.direct_bases(cur)
            for var i: usize = 0; i < bases.size(); ++i {
                var *c  = bases[i]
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
                out.push(c)
            }
        }
    }

    /// The base records record type `of` names itself, in declaration
    /// order, each read through `of` (base_through).
    pub fn direct_bases(self, of: *Type) -> [*Type] {
        var out:   [*Type]
        var *body?         = self.sc->record_body(of)
        if body == &null {
            return out
        }

        var bases = self._bases_of(NameLookup::representative(body))
        for var i: usize = 0; i < bases.size(); ++i {
            var *c? = self.base_through(of, bases.get(i))
            if c != &null {
                out.push(unwrap!(c))
            }
        }

        return out
    }

    /// The record edge `e` of record type `of` names, read through `of`'s
    /// own arguments: `Mixin<T>` on `class Seven<T>` is `Mixin<i32>` for
    /// `Seven<i32>`. The one hop of every walk over a record's bases
    /// (derives_from, base_records, bind_from_record); each hop takes fresh
    /// bindings, since a base is read through the record it is a base OF.
    /// A parameter nothing binds (a nested record's enclosing one) leaves
    /// the base as written, which still names the right entity. Null when
    /// the edge is unresolved or names no record.
    pub fn base_through(self, of: *Type?, e: *InheritEdge?) -> *Type? {
        if e == &null || is_null_addr(e->base) {
            return &null
        }

        var *c? = canon_unqual(e->base->canonical)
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
            var *sub? = s.substitute(c)
            if sub != &null && isa_and_present<RecordType>(canon_unqual(sub)) {
                c = canon_unqual(sub)
            }
        }

        return c
    }

    /// The instance of record `want` (a pattern's or a partial
    /// specialization's representative) that record
    /// `rec` is or has as a base, read through the arguments on the way
    /// (base_through): `P<[i32]>` of `Q<i32>`, `class <U> Q derives P<[U]>`.
    /// A parameter has the bases of the classes its `derives` bounds name.
    /// The first found, as bind_from_record keeps; null when there is none.
    fn base_instance(self, rec: *Type?, want: *Decl?, depth: u32 = 0) -> *Type? {
        var *c? = canon_unqual(rec)
        if c != &null && isa<GenericParamType>(c) {
            var bs = self.tu.bound_classes(unwrap!(c))
            for var i: usize = 0; i < bs.size(); ++i {
                var *hit? = self.base_instance(bs[i], want, depth + 1)
                if hit != &null {
                    return hit
                }
            }

            return &null
        }

        var *r? = dyn_cast_if_present<RecordType>(c)
        if r == &null || r->decl == &null || depth > DERIVES_WALK_DEPTH_MAX {
            return &null
        }

        if NameLookup::representative(self.tu.pattern_of(r->decl)) == want {
            return r
        }

        // a partial specialization's members are its own, not the primary's
        var *body? = NameLookup::representative(self.sc->record_body(r))
        if body == &null {
            return &null
        }

        if body == want {
            return r
        }

        var bases = self._bases_of(body)
        for var i: usize = 0; i < bases.size(); ++i {
            var *hit? = self.base_instance(
                self.base_through(r, bases.get(i)),
                want,
                depth + 1,
            )

            if hit != &null {
                return hit
            }
        }

        return &null
    }

    /// The record static member `m` is spelled through when a path names it
    /// through `rec`: the base instance that declares it when that base is a
    /// generic one (`N::mk` of `class N derives P<i32>` is `P<i32>::mk`),
    /// else canonical `rec`. The member's decl is the base pattern's, so a
    /// `rec` with no arguments of its own says nothing about them. An
    /// interface's member goes through its witness, never through a base.
    fn declaring_record(self, rec: *Type?, m: *Decl?) -> *Type? {
        if m == &null || m->semantic_dc == &null || !unwrap!(m->semantic_dc)->is_type_scope() {
            return canon_unqual(rec)
        }

        var *home? = NameLookup::representative(
            self.tu.pattern_of(unwrap!(m->semantic_dc)->owner_decl()),
        )

        if home == &null || isa<InterfaceDecl>(home) {
            return canon_unqual(rec)
        }

        var *hit? = dyn_cast_if_present<RecordType>(
            self.base_instance(rec, home),
        )

        if hit == &null || hit->args.size() == 0 && hit->outer == &null {
            return canon_unqual(rec)
        }

        return hit
    }

    /// What a member of extension `ext` takes as its receiver when it is
    /// reached through `recv`: the instance of the extended record that
    /// `recv` is or derives (`P<i32>` for `extend <T> P<T>` through
    /// `class N derives P<i32>`), else `recv`.
    fn extension_receiver(self, ext: *ExtensionDecl?, recv: *Type?) -> *Type? {
        var *d? = self.tu.extended_record(ext)
        if d == &null {
            return recv
        }

        var *hit? = self.base_instance(recv, NameLookup::representative(d))
        return if (hit != &null) => (hit) else => recv
    }

    priv fn _bases_of(self, d: *Decl?) -> FrozenList<InheritEdge> {
        if isa_and_present<ClassDecl>(d) {
            return cast<ClassDecl>(unwrap!(d))->derives_list
        }

        if isa_and_present<InterfaceDecl>(d) {
            return cast<InterfaceDecl>(unwrap!(d))->derives_list
        }

        return create_empty_frozen_list<InheritEdge>()
    }

    /// # default values

    /// Empty when a value of `t` can be built from nothing; otherwise why
    /// not, phrased to follow "and" ("'x' is declared without an
    /// initializer, and ..."). variables.mdx: a number or a pointer is 0 /
    /// null, a nullable is null, a record with a usable constructor callable
    /// on `self` alone is that, an array is its elements'. `bool` has no zero
    /// state to assume, a record without such a constructor (none at all,
    /// or one deleted) is never built, and an enum with payloads, or a closed
    /// one with no variant of value 0, has no variant to pick. Imported C++
    /// types and dependent ones answer empty: clang and instantiation decide them, except a C++ record clang
    /// already says has no usable default constructor. An instance of a
    /// record that declares no constructor is judged by its own fields and
    /// bases, its pattern's read through its arguments (`Box<bool>` of
    /// `class <T> Box { var v: T }` has none, for `v`), and so is a tuple,
    /// an instance like any other: it has a default only when every element
    /// has one (`(bool, i32)` has none, for element 0). One answer for every
    /// binding that has no initializer: a local, a static (InitCheck), a
    /// field a constructor must build (CtorInitCheck) and a base
    /// (BaseInitCheck).
    pub fn why_no_default(self, t: *Type?) -> string {
        return self._why_no_default(t, 0, false)
    }

    /// The implicit default construction `n`, `R()` of record type `rec`, has
    /// nothing to build: SC250E at `n`, which is poisoned. A part of `rec`
    /// with no value to assume may stay unset: MoveCheck follows it to its
    /// first read.
    fn reject_default_call(self, n: *CallExpr, rec: *Type?) -> bool {
        var why = self.why_no_default_leaving_unset(rec)
        if why.is_empty() {
            return false
        }

        var *d = unwrap!(self.tu.record_decl(rec))
        var nm = self.tu.decl_name(d)
        self.sc->diag->report(
            DiagID::SC250E,
            n->range.start,
            f"'{nm}()' cannot be called: {why}",
        ).first(n->range)->note(
            DiagCode(DiagID::SC250N),
            d->range.start,
            f"'{nm}' declared here",
        )->child_first(d->range)->emit()
        n->poison()
        return true
    }

    /// why_no_default for a local, whose reads delayed init follows
    /// (MoveCheck): a record that declares no constructor is built by its
    /// implicit default constructor even when a field of it has a type with
    /// no value to assume (no_value_to_assume, an array of what
    /// may stay unset, a record of the same kind). That field stays unset
    /// until the local sets it, and a read before that is SC179E at the
    /// read. The fields left unset are in `unset`. A tuple and an array are
    /// still judged by why_no_default: their elements are not tracked.
    fn why_no_default_leaving_unset(self, t: *Type?) -> string {
        self.unset         = UnsetParts()
        self._unset_prefix = ""
        return self._leaving_unset(t, 0)
    }

    /// A type parameter, or an associated type of one, that no bound gives
    /// a constructor taking no arguments has no default: a local of it holds
    /// no object until a whole assignment builds it, as a `bool` does
    /// (MoveCheck). A generic body is judged by its bounds, once, never by
    /// the instance an argument makes. Empty for any other type, and for a
    /// parameter that C++ checks (`: type`).
    pub fn why_param_no_default(self, t: *Type?) -> string {
        if t == &null {
            return ""
        }

        var *gp? = self.tu.op_checked_param(t)
        var *a?  = dyn_cast_if_present<AssocType>(canon_unqual(t))
        if a != &null {
            gp = self.tu.op_checked_param(a->base)
        }

        if gp == &null || self.bounds_construct(t, 0) {
            return ""
        }

        var ts = self.tu.str(t)
        return f"no bound of '{ts}' declares a constructor taking no arguments, so it has no default"
    }

    /// Why a type parameter leaves `= default` on a value of type `t` with
    /// nothing to build: why_param_no_default of `t`, or of an element of the
    /// array or the tuple it is, at any depth. The word asks for a default of
    /// each element, which the declaration without it does not. Empty for
    /// every other type; a list, a map and a nullable have a default
    /// whatever their argument is
    pub fn why_param_default_refused(self, t: *Type?) -> string {
        var *el? = self.tu.element_of(t)
        if el != &null {
            return self.why_param_default_refused(el)
        }

        if !self.tu.is_tuple(t) {
            return self.why_param_no_default(t)
        }

        var elems = self.tu.tuple_elems(t)
        for var i: usize = 0; i < elems.size(); ++i {
            var why = self.why_param_default_refused(elems[i])
            if !why.is_empty() {
                return f"element {i} of '{self.tu.str(t)}' has no default ({why})"
            }
        }

        return ""
    }

    /// Why `= default` on the field `f` is refused: its type has no default.
    /// The parts of a record that stay unset are no reason: they are
    /// followed to their first read, as on a field without the word. Empty
    /// for a field without it, and for an `eval` one, which needs a value
    /// written (SC185E)
    fn why_default_refused(self, f: *FieldDecl) -> string {
        if !f->default_init.is_valid()
            || f->is_eval()
            || f->type_ == &null
            || unwrap!(f->type_)->canonical == &null {
            return ""
        }

        var *t? = unwrap!(f->type_)->canonical
        var why = self.why_param_default_refused(t)
        if !why.is_empty() {
            return why
        }

        return if (f->is_static()) => (self.why_no_default(t))
               else => self.why_no_default_leaving_unset(t)
    }

    /// The parts a value of `t` built from nothing leaves unset, appended
    /// to `unset` under `prefix` ("" or "f."). False, the parts unsaid,
    /// when it cannot be built from nothing even so.
    pub fn collect_unset(self, t: *Type?, const prefix: string) -> bool {
        self._unset_prefix = prefix.copy()
        return self._leaving_unset(t, 0).is_empty()
    }

    /// The fields of `rd` the brace initializer `e` leaves out, matched by
    /// name as EmitIR matches a record's fields to the braces.
    fn omitted_fields(self, e: *Expr, rd: *Decl) -> [*FieldDecl] {
        var given                       = init_fields(e)
        var names: llvm::StringMap<u64>
        for var j: usize = 0; j < given.size(); ++j {
            names.try_emplace(
                kairo::sref(self.sc->ctx->get_spelling(given.get(j)->name)),
                j as u64,
            )
        }

        var out: [*FieldDecl]
        var fs                = decl_fields(rd)
        for var i: usize = 0; i < fs.size(); ++i {
            var *f = fs[i]
            if is_null_addr(f) || f->is_poisoned() {
                continue
            }

            var fnm = self.sc->ctx->get_spelling(f->name)
            if names.find(kairo::sref(fnm)) == names.end() {
                out.push(f)
            }
        }

        return out
    }

    /// Those of `fs` built from nothing whose type only an instance decides:
    /// whether it has a default is that instance's answer
    fn by_instance(self, const fs: [*FieldDecl]) -> [*FieldDecl] {
        var out: [*FieldDecl]
        for var i: usize = 0; i < fs.size(); ++i {
            if is_null_addr(fs[i]) || !self.built_from_nothing(fs[i]) {
                continue
            }

            var *t? = fs[i]->type_
            if t != &null
                && t->canonical != &null
                && unwrap!(t->canonical)->is_dependent() {
                out.push(fs[i])
            }
        }

        return out
    }

    /// Field `f` of the record type `of`, left out of a brace initializer:
    /// what of it stays unset, appended to `unset` at `path` (the field
    /// itself when its type has no value to assume, its own fields when it
    /// is a record that declares no constructor). Nothing for a field built
    /// another way (an initializer, `const`, static).
    fn collect_unset_field(self, of: *Type?, f: *FieldDecl, const path: string) {
        if !self.built_from_nothing(f) || f->storage == StorageClass::Const {
            return
        }

        var *st? = self.field_through(of, f)
        if st == &null || !self.can_leave_unset(st) {
            return
        }

        if self._unset_leaf(st, 0) {
            self.unset.add(path, f, self.why_no_default(st))
            return
        }

        self.collect_unset(st, path.copy() + ".")
    }

    /// A value of `t` built from nothing may leave a part unset that
    /// delayed init then follows: `t` has no value to assume (bool, a
    /// mask, a safe pointer, an array of what may stay unset), or it is a
    /// Kairo record that declares no constructor and is built from nothing
    /// with such fields unset. Not a tuple (its elements are not tracked),
    /// an enum with payloads or a record with no default constructor:
    /// those have no storage to leave unset.
    fn can_leave_unset(self, t: *Type?) -> bool {
        return self._can_leave_unset(t, 0)
    }

    priv fn _can_leave_unset(self, t: *Type?, depth: u32) -> bool {
        var *u? = canon_unqual(t)
        if u == &null || depth > 16 {
            return false
        }

        if self._unset_leaf(u, depth) {
            return true
        }

        var *rd? = self.tu.default_record(u)
        if rd == &null || self.tu.is_tuple_decl(rd) || self.tu.declares_ctor(unwrap!(rd)) {
            return false
        }

        var s = Substitution(self.sc)
        return s._leaving_unset(u, depth + 1).is_empty()
    }

    /// `t` stays unset whole: no value to assume, or an array of what may
    /// stay unset (its elements are not tracked, so the field is one part).
    priv fn _unset_leaf(self, t: *Type?, depth: u32) -> bool {
        var *el? = self.tu.element_of(t)
        if el != &null {
            return self._can_leave_unset(el, depth + 1)
        }

        return no_value_to_assume(t)
    }

    priv fn _leaving_unset(self, t: *Type?, depth: u32) -> string {
        var was = self._leave_unset
        self._leave_unset = true
        var w = self._why_no_default(t, depth, false)
        self._leave_unset = was
        return w
    }

    /// Field `f`'s type read through the record type `of`'s arguments.
    fn field_through(self, of: *Type?, f: *FieldDecl) -> *Type? {
        if f->type_ == &null || unwrap!(f->type_)->canonical == &null {
            return &null
        }

        var *ft? = canon_unqual(unwrap!(f->type_)->canonical)
        return canon_unqual(
            Substitution(self.sc).member_through(canon_unqual(of), ft),
        )
    }

    /// `depth` bounds the walk into fields: a by-value cycle is
    /// TypeCycleCheck's error, but this question may be asked before it
    /// poisons the cycle, and must not recurse forever meanwhile. `edge`:
    /// `t` is held by value by a field or a base, where a record that is
    /// only forward-declared is already TypeCycleCheck's SC227E, so it
    /// answers empty instead of a second error for the same edge.
    priv fn _why_no_default(self, t: *Type?, depth: u32, edge: bool) -> string {
        if t == &null || depth > 16 {
            return ""
        }

        var *el? = self.tu.element_of(t)
        if el != &null && self._leave_unset {
            // an element's parts are not tracked: judged as if nothing may
            // stay unset
            var s = Substitution(self.sc)
            return s._why_no_default(canon_unqual(el), depth + 1, edge)
        }

        if el != &null {
            return self._why_no_default(canon_unqual(el), depth + 1, edge)
        }

        if self.tu.is_bool(t) {
            return "'bool' has no zero state: a default would have to guess true or false"
        }

        var *lv? = dyn_cast_if_present<LaneVectorType>(canon_unqual(t))
        if lv != &null && lv->is_mask {
            return f"'{lv->spelling()}' has no zero state: each lane is true or false, as a 'bool' is"
        }

        if self.tu.nullable_inner(t) != &null {
            return ""
        }

        // pointers.mdx: a safe `*T` is never null, so null is no default for
        // it; `*T?` (above) and `unsafe *T` keep theirs
        var *pt? = dyn_cast_if_present<PointerType>(canon_unqual(t))
        if pt != &null && !pt->is_unsafe_ptr {
            return f"'{self.tu.str(t)}' is a safe pointer, which is never null, so it has no default"
        }

        var *en? = self.tu.payload_enum(t)
        if en != &null {
            var en_nm = self.sc->ctx->get_spelling(en->name)
            return f"'{en_nm}' is an enum with payloads, so no variant is its default"
        }

        var *ze? = enum_without_zero(t)
        if ze != &null {
            var ze_nm = self.sc->ctx->get_spelling(ze->name)
            return f"'{ze_nm}' is an enum with no variant of value 0, so no variant is its default"
        }

        var *xd? = self.tu.record_decl(t)
        var *xl? = decl_layout(xd)
        // the braces build a left-out C++ aggregate from `{}`, which gives a
        // `const` number its 0 where the default constructor is deleted
        var braced = self._const_left_out && xl != &null && xl->empty_list_init
        if decl_is_imported(xd) && xl != &null && xl->known && xl->no_default_ctor && !braced {
            var xn = self.tu.decl_name(xd)
            return f"'{xn}' has no default constructor"
        }

        var *rd? = self.tu.default_record(t)
        if rd == &null {
            return ""
        }

        // a tuple's elements are not tracked either (see the array above)
        if self._leave_unset && self.tu.is_tuple_decl(rd) {
            var s = Substitution(self.sc)
            return s._why_no_default(t, depth, edge)
        }

        var nm = self.tu.decl_name(rd)
        if self.sc->only_forward(rd) {
            if edge {
                return ""
            }

            return f"'{nm}' is only forward-declared, so there is nothing to build"
        }

        var *dc? = self.tu.default_ctor_of(rd)
        if dc == &null && !self.tu.declares_ctor(rd) {
            return self._why_no_implicit(canon_unqual(t), rd, depth)
        }

        if dc == &null {
            return f"'{nm}' has no default constructor (declare 'fn {nm}(self)')"
        }

        if dc->body_kind == FnBodyKind::Delete {
            return f"the default constructor of '{nm}' is deleted"
        }

        return ""
    }

    /// A record that declares no constructor has the implicit default one
    /// (interfaces-requirements.mdx: "A type that declares no constructor at
    /// all has the implicit one"), and it builds every base and field from
    /// nothing, so it exists exactly when each of them can be: a field with
    /// an initializer, or whose type has a default. A `const` field without
    /// an initializer cannot (a constructor must give it its one value,
    /// classes.mdx), unless braces leave out the `const` field that holds the
    /// record: they build it with no constructor, and _why_const_left_out
    /// judges the field by its type. Empty when
    /// it exists; otherwise why not, naming the first base or field that
    /// stops it. `rd` is the body that serves the unqualified record type
    /// `of` (TypeUtil::default_record): `of` itself, or the pattern of the
    /// instance `of` is, whose bases and fields are then read through
    /// `of`'s arguments. A base or field still dependent there answers
    /// empty, as every dependent type does.
    ///
    /// What `rd`'s own declaration is judged by answers empty here, so a
    /// use of the record is not a second error for it: a base
    /// TypeUtil::base_checked_at_decl names (BaseInitCheck reports it at
    /// the class) unless `is_global` counts it, and a field _why_field_through
    /// leaves to InitCheck. A base that is a type parameter is its argument,
    /// which ConformanceChecking judges where the instance is named
    priv fn _why_no_implicit(self, of: *Type?, rd: *Decl, depth: u32) -> string {
        var nm = self.tu.decl_name(rd)
        if decl_is_instance(self.tu.record_decl(of)) {
            nm = self.tu.str(of)
        }

        if isa<ClassDecl>(rd) {
            var *bases = &cast<ClassDecl>(rd)->derives_list
            for var i: usize = 0; i < bases->size(); ++i {
                var *e = bases->get(i)
                if is_null_addr(e) || is_null_addr(e->base) || e->base->canonical == &null {
                    continue
                }

                if self.tu.param_edge(e) != &null {
                    continue
                }

                if self.tu.base_checked_at_decl(e->base) != &null {
                    // BaseInitCheck judges such a base at the class; one
                    // that may leave a field unset hands that field to the
                    // class as its own, followed to its first read
                    if self._leave_unset {
                        var n0 = self.unset.size()
                        var bw = self._why_no_default(
                            self.base_through(of, e),
                            depth + 1,
                            true,
                        )

                        if !bw.is_empty() {
                            self.unset.cut(n0)
                        }

                        continue
                    }

                    if !self.is_global {
                        continue
                    }

                    var *bt? = self.base_through(of, e)
                    var bw   = self._why_no_default(bt, depth + 1, true)
                    if !bw.is_empty() && self.can_leave_unset(bt) {
                        return f"'{nm}' has no default constructor: the implicit one cannot build its base ({bw})"
                    }

                    continue
                }

                var bw = self._why_no_default(
                    self.base_through(of, e),
                    depth + 1,
                    true,
                )

                if !bw.is_empty() {
                    return f"'{nm}' has no default constructor: the implicit one cannot build its base ({bw})"
                }
            }
        }

        var fs = decl_fields(rd)
        for var i: usize = 0; i < fs.size(); ++i {
            var *f = fs[i]
            if !self.built_from_nothing(f) {
                continue
            }

            var fnm      = self.sc->ctx->get_spelling(f->name)
            var is_const = f->storage == StorageClass::Const
            // braces build a record with no virtual method in place, where a
            // const number left out is 0; one with a virtual method only its
            // constructor builds, and there is none to give the value
            if is_const && (!self._const_left_out || self.tu.is_polymorphic(rd)) {
                var none = if (f->default_init.is_valid()) => ("neither does '= default'")
                           else => "it has no initializer"
                return f"'{nm}' has no default constructor: the implicit one cannot give const field '{fnm}' a value, and {none}"
            }

            // a field left unset is recorded under its path; a nested
            // record's own unset fields under the field's
            var pre = self._unset_prefix.copy()
            var n0  = self.unset.size()
            if self._leave_unset {
                self._unset_prefix = pre.copy() + fnm + "."
            }

            var fw = if (is_const) => (self._why_const_left_out(
                         of,
                         f,
                         depth + 1,
                     ))
                     else => self._why_field_through(of, rd, f, depth + 1)
            self._unset_prefix = pre.copy()
            if !fw.is_empty() && self._leave_unset {
                var *st? = self.field_through(of, f)
                if st != &null && self._unset_leaf(st, depth + 1) {
                    self.unset.cut(n0)
                    self.unset.add(pre.copy() + fnm, f, fw)
                    continue
                }
            }

            if !fw.is_empty() && self.tu.is_tuple_decl(rd) {
                // a tuple's fields are its elements, in order; `_0` is a name
                // nobody wrote
                return f"element {i} of '{nm}' has no default ({fw})"
            }

            if !fw.is_empty() {
                var none = if (f->default_init.is_valid()) => ("which starts from '= default'")
                           else => "which has no initializer"
                return f"'{nm}' has no default constructor: the implicit one cannot build field '{fnm}', {none} ({fw})"
            }
        }

        return ""
    }

    /// Why field `f` of `rd`, the body that serves the record type `of`,
    /// cannot be built from nothing there: its type, read through `of`'s
    /// arguments, has no default. Empty when it can be, and when `rd`'s
    /// declaration already answers for the field
    /// (TypeUtil::fields_checked_at_decl): a field whose declared type has
    /// no default is InitCheck's error at the record, and one no argument
    /// changes is the same at every instance. So of such a record only a
    /// field a generic parameter decides is judged here, at an instance.
    priv fn _why_field_through(self, of: *Type?, rd: *Decl, f: *FieldDecl, depth: u32) -> string {
        if !self.built_from_nothing(f) || f->type_ == &null || unwrap!(f->type_)->canonical == &null {
            return ""
        }

        var *ft? = canon_unqual(unwrap!(f->type_)->canonical)
        var *st? = canon_unqual(Substitution(self.sc).member_through(of, ft))

        var w = self._why_no_default(st, depth, true)
        if w.is_empty() || !self.tu.fields_checked_at_decl(rd) {
            return w
        }

        // a field that may stay unset is not the declaration's to judge:
        // delayed init follows it to its first read. Asked only on a
        // failure, so a valid record is walked once per level.
        if self.can_leave_unset(ft) {
            return w
        }

        if st == ft {
            return ""
        }

        var s = Substitution(self.sc)
        return if (s._why_no_default(ft, depth, true).is_empty()) => (w) else => ""
    }

    /// Why field `f` cannot be built from nothing by its record's implicit
    /// default constructor, as the record's declaration sees it: its
    /// declared type has no default (why_no_default). Empty when `f` has an
    /// initializer, is static, eval or an anonymous union's, is `const` (an
    /// aggregate initializer gives it its one value, structures.mdx;
    /// _why_no_implicit answers for it at a use), or its type has a
    /// default.
    fn why_field_has_no_default(self, f: *FieldDecl) -> string {
        if f->storage == StorageClass::Const
            || !self.built_from_nothing(f)
            || f->type_ == &null
            || unwrap!(f->type_)->canonical == &null {
            return ""
        }

        return self._why_no_default(
            canon_unqual(unwrap!(f->type_)->canonical),
            0,
            true,
        )
    }

    /// Why a brace initializer of the record type `of` that leaves field
    /// `f` out cannot build it: the field then starts from its type's
    /// default, as the implicit default constructor would build it, and
    /// its type there has none (_why_field_through). A `const` field may not
    /// stay unset either: nothing can set it after the braces, and the
    /// record's declaration does not judge it (why_field_has_no_default).
    fn why_omitted_field_has_no_default(self, of: *Type?, f: *FieldDecl) -> string {
        var *rd? = self.tu.default_record(of)
        if rd == &null {
            return ""
        }

        if f->storage == StorageClass::Const {
            return self._why_const_left_out(of, f, 0)
        }

        var w = self._why_field_through(canon_unqual(of), rd, f, 0)
        if w.is_empty() || self.tu.declares_ctor(unwrap!(rd)) {
            return w
        }

        // a record that declares no constructor may leave it unset: its
        // first read is delayed init's error (MoveCheck)
        var *st? = self.field_through(of, f)
        return if (st != &null && self.can_leave_unset(st)) => ("") else => w
    }

    /// Why braces may not leave out `const` field `f` of the record type
    /// `of`: its type has no default. One answer for a field of the braces'
    /// own record and for one as deep inside a `const` field they leave out.
    priv fn _why_const_left_out(self, of: *Type?, f: *FieldDecl, depth: u32) -> string {
        if !self.built_from_nothing(f) {
            return ""
        }

        var was = self._const_left_out
        self._const_left_out = true
        var w = self._why_no_default(self.field_through(of, f), depth, true)
        self._const_left_out = was
        return w
    }

    /// Adds to `out` what a value of type `t` built from nothing runs: the
    /// constructor `t` declares for it, or, through the implicit one, each
    /// field's initializer and what every base and every other field runs.
    /// Nothing for a type whose default is a stored value (stores_default);
    /// `unknown` for one no rule here covers. `field` and `is_base` say what
    /// part the value is (DefaultRun)
    pub fn add_default_runs(self,
                            t:       *Type?,
                            out:     *DefaultRuns,
                            depth:   u32         = 0,
                            field:   *FieldDecl? = null,
                            is_base: bool        = false) {
        // a declaration's type is as written, a node's is canonical
        var *u? = self.tu.object_of(t)
        if u == &null {
            out->unknown = true
            return
        }

        if depth > 16 {
            out->unseen = true
            return
        }

        var *el? = self.tu.element_of(u)
        if el != &null {
            self.add_default_runs(el, out, depth + 1, field, is_base)
            return
        }

        var *d? = self.tu.record_decl(u)
        if (!isa_and_present<ClassDecl>(d))
            && (!isa_and_present<StructDecl>(d))
            && !isa_and_present<UnionDecl>(d) {
            if !stores_default(u) && as_lane(u) == &null && !self.tu.is_nullptr_t(u) {
                out->unknown = true
            }

            return
        }

        var *rd? = self.sc->body_of(d)
        if decl_is_imported(d) || decl_is_imported(rd) {
            var *l? = decl_layout(d)
            if l == &null || !l->known || !l->trivial_default_ctor {
                out->unseen = true
            }

            return
        }

        if rd == &null {
            out->unknown = true
            return
        }

        var *ctor? = self.tu.default_ctor_of(unwrap!(rd))
        if ctor != &null {
            out->declared.push(DefaultRun(unwrap!(ctor), field, is_base, out->via.copy()))
            if ctor->body_kind != FnBodyKind::Default {
                out->ctors.push(unwrap!(ctor))
                return
            }
        }

        out->via.push(unwrap!(rd))
        self._add_base_runs(u, rd, out, depth)
        var fs = decl_fields(rd)
        for var i: usize = 0; i < fs.size(); ++i {
            self._add_field_runs(u, fs[i], out, depth)
        }

        out->via.pop()
    }

    /// The same for the brace initializer `e`: what its bases and the
    /// fields it leaves out run; for empty braces, what the whole value does.
    pub fn add_brace_runs(self, e: *Expr, out: *DefaultRuns) {
        var given = init_fields(e).size()
        var *d?   = self.tu.record_decl(e->type_)
        var *rd?  = self.sc->body_of(d)
        if given == 0 || rd == &null {
            self.add_default_runs(e->type_, out)
            return
        }

        var omitted = self.omitted_fields(e, unwrap!(rd))
        if decl_is_imported(d) || decl_is_imported(rd) {
            if omitted.size() > 0 || decl_bases(rd).size() > 0 {
                self.add_default_runs(e->type_, out)
            }

            return
        }

        out->via.push(unwrap!(rd))
        self._add_base_runs(e->type_, rd, out, 0)
        for var i: usize = 0; i < omitted.size(); ++i {
            self._add_field_runs(e->type_, omitted[i], out, 0)
        }

        out->via.pop()
    }

    priv fn _add_base_runs(self, of: *Type?, rd: *Decl?, out: *DefaultRuns, depth: u32) {
        var bases = decl_bases(rd)
        for var i: usize = 0; i < bases.size(); ++i {
            self.add_default_runs(
                self.base_through(of, bases.get(i)),
                out,
                depth + 1,
                null,
                true,
            )
        }
    }

    priv fn _add_field_runs(self, of: *Type?, f: *FieldDecl?, out: *DefaultRuns, depth: u32) {
        if f == &null || f->is_static() {
            return
        }

        if field_has_init(unwrap!(f)) {
            out->fields.push(unwrap!(f))
            return
        }

        self.add_default_runs(self.field_through(of, unwrap!(f)), out, depth + 1, f)
    }

    /// `f` is an instance field with no initializer of any kind, which the
    /// implicit default constructor has to build from nothing.
    fn built_from_nothing(self, f: *FieldDecl?) -> bool {
        if f == &null || f->is_anonymous_union {
            return false
        }

        if f->storage == StorageClass::Static || f->storage == StorageClass::Eval {
            return false
        }

        return !field_has_init(unwrap!(f))
    }
}
