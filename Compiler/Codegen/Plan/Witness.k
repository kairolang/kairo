/// --- The Kairo Project ----------------------- Codegen/Plan/Witness.k --- ///
///
///   EmitPlan, part: witnesses. The witness pieces an interface-bound call
///   needs (Compiler/Spec/Witnesses.md#emission): the primary, the rows for
///   each conforming type, their bounds and signatures, and what each depends
///   on.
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

import AST::Context::InstantiationRegistry::{
    ConformanceRow,
    InstanceEntry,
}
import AST::DeclFacts
import AST::LangItems::{
    LowerTargets,
    WellKnownType,
}
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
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
import AST::Node::Expressions::ConstraintExpr
import AST::Node::Types::{
    GenericParamType,
    NullableType,
}
import AST::ParamMode::ParamMode
import Codegen::Interface::Witness::{
    EmitWitness,
    WitnessPiece,
}
import Codegen::Plan::Admit
import Codegen::Plan::Early
import Codegen::Plan::EmitPlan::{
    EmitPlan,
    OwnText,
    PlanMode,
    PlanNeed,
}
import Codegen::Plan::Layout
import Codegen::Plan::Roots
import Codegen::Spell::Spell::Speller
import Support::NullAddr::is_null_addr

extend EmitPlan {
    /// # Witnesses (Compiler/Spec/Witnesses.md#emission)

    /// `iface`'s primary and concept, created on first touch. Its deps are the
    /// by-value records its forwarders' signatures name (an inline definition
    /// lays them out); a concept conjoins its bases' concepts, so their
    /// primaries come first.
    fn _witness_primary(self, iface_in: *Decl?) -> usize {
        var own = OwnText(&self)
        var *iface? = Speller::rep(
            DeclFacts::decl_pattern(Speller::rep(iface_in)),
        )

        for var i: usize = 0; i < self._witnesses.size(); ++i {
            if self._witnesses[i].iface == iface && self._witnesses[i].row == &null {
                return i
            }
        }

        var fresh = WitnessPiece()
        fresh.iface = iface
        fresh.key   = self._spell.witness_name(iface)
        self._witnesses.push(fresh)
        var k = self._witnesses.size() - 1

        // Every requirement it derives is its own member (InterfaceComposition),
        // and its concept conjoins no base's: no base primary is needed first.
        var ms = EmitWitness(self._cg, &self._spell).members(
            cast<Declarations::InterfaceDecl>(unwrap!(iface)),
        )

        for var i: usize = 0; i < ms.size(); ++i {
            var *m? = ms[i]
            if m == &null || m->is_poisoned() {
                continue
            }

            self._witness_sig(k, m)
        }

        return k
    }

    /// `row`'s specialization, when the primary does not serve it (§7b.4):
    /// after the primary, the conformer complete, and every extension scope
    /// it forwards to defined.
    fn _witness_row(self, row: *ConformanceRow?) {
        if row == &null || row->iface_decl == &null {
            return
        }

        var own = OwnText(&self)
        // The rows its associated types' bounds rest on come with it, whether
        // or not this row needs a specialization of its own: a body reaching
        // `T::Item::Inner` spells `Holder_witness<Purse>` (ConformanceRow::
        // assoc_rows). So do the rows its witnesses' extension bounds rest
        // on (ConformanceRow::bound_rows). Once each: a row may name itself
        // through a bound.
        var seen = false
        for var i: usize = 0; i < self._assoc_seen.size(); ++i {
            if self._assoc_seen[i] == row {
                seen = true
            }
        }

        if !seen {
            self._assoc_seen.push(row)
            for var i: usize = 0; i < row->assoc_rows.size(); ++i {
                self._witness_row(row->assoc_rows[i])
            }

            for var i: usize = 0; i < row->bound_rows.size(); ++i {
                self._witness_row(row->bound_rows[i])
            }
        }

        // The conformer complete, whichever witness serves the row: the
        // primary's members are `requires`-guarded on `&A::alloc` and the like,
        // which an incomplete A fails, so a concept on a type this TU only
        // names as a generic argument (`alloc_bytes<System>`) would be false
        // and the call rejected. A specialization's _witness_dep below makes it
        // complete too, but a row the primary serves never reaches that. A
        // generic row's conformer is dependent: its template is handled there.
        // A refused row may be its own conformer's (InstanceEntry::rows), which
        // is then being admitted
        if !EmitWitness::is_generic_row(row) && !(seen && row->refused) {
            self._admit_type(row->conformer, PlanNeed::Complete)
        }

        self._note_array_record(row->conformer)

        var *iface? = Speller::rep(row->iface_decl)
        self._witness_primary(iface)
        var ew = EmitWitness(self._cg, &self._spell)
        // A generic declared row's partial specialization is this row's witness
        // already (§7b.3): admitting it, never a full one beside it, keeps one
        // definition per conformance. This holds only when it is emitted at all. Were the
        // primary to serve the generic row but not this one, the full one is
        // still the only witness this row has.
        var *g? = row->covered_by
        if g != &null && ew.needs_specialization(g) {
            self._witness_row(g)
            return
        }

        if !ew.needs_specialization(row) {
            return
        }

        // Keyed with usize / isize folded: where
        // the target spells usize as u64's C++ type, `Hash_witness<usize>` and
        // `Hash_witness<u64>` are one C++ class, and a second definition is a
        // clang redefinition. The first row in wins; two conformances of one C++
        // type must agree (base/hash.k's do: both hash the 64-bit value).
        // A generic row is keyed with its declaring decl's parameters spelled
        // by position, head and requires-clause included: `class <T> Box impl
        // I` and `extend <E> Box<E> impl I` are one conformance, and C++
        // takes their two partials over `Box<T>` / `Box<E>` as one
        // specialization defined twice. A differently constrained head is a
        // different partial, so it keys apart.
        var generic = EmitWitness::is_generic_row(row)
        var *was?   = self._spell.rename_tparams
        var key     = ""
        self._spell.fold_sizes = true
        if generic {
            self._spell.rename_tparams = Speller::rep(row->declared)
            key = self._spell.template_head(Speller::rep(row->declared))
        }

        key += self._spell.witness_name(iface) + self._spell.witness_args(
            self._spell.type_specifier(row->conformer),
            row->iface,
        )

        self._spell.rename_tparams = was
        self._spell.fold_sizes     = false
        var k = self._witnesses.size()
        for var i: usize = 0; i < self._witnesses.size(); ++i {
            var *o? = self._witnesses[i].row
            if o != &null && (o == row || self._witnesses[i].key == key) {
                // One class cannot be both: the row that holds replaces one
                // refused in a file that does not see its extension.
                if !row->ok || o->ok {
                    return
                }

                k                      = i
                self._witnesses[i].row = row
                break
            }
        }

        if k == self._witnesses.size() {
            var fresh = WitnessPiece()
            fresh.iface = iface
            fresh.row   = row
            fresh.key   = key.copy()
            fresh.after.push(unwrap!(iface))
            self._witnesses.push(fresh)
        }

        self._witness_dep(k, row->conformer)
        // An array met through its slice view builds the view by value in
        // the member's body.
        self._witness_dep(k, row->view)
        if EmitWitness::is_generic_row(row) && isa_and_present<RecordType>(row->conformer) {
            // A partial specialization names the conformer's template, which
            // _witness_dep leaves alone as dependent: the primary must be
            // declared, and is defined first, as a full specialization's is.
            var *cd? = self.layout_decl(cast<RecordType>(unwrap!(row->conformer))->decl)

            if cd != &null && !DeclFacts::decl_is_imported(cd) {
                var *o = self._outermost_type(cd)
                self._admit(o, PlanNeed::Complete)
                self._witness_add_dep(k, o)
            }
        }

        // The head spells the conformer, and a nested record in it
        // (`Copyable_witness<Outer::A*>`, `Hash_witness<Box<Outer::A>>`) names
        // its owner, which C++ needs complete there; _witness_dep orders only
        // a by-value record.
        var owners: [*Decl]
        self._nested_owners(row->conformer, &owners)
        for var i: usize = 0; i < owners.size(); ++i {
            self._witness_add_dep(k, owners[i])
        }

        // It forwards to nothing.
        if row->refused {
            return
        }

        // Each at the arguments its member is spelled with: a generic
        // interface's `-> V` returns the row's own type by value.
        var *at_row?                   = ew._subst_of(row->iface)
        var subs:    [*InstanceEntry?]
        var ms = ew.members_with(
            cast<Declarations::InterfaceDecl>(unwrap!(iface)),
            &subs,
            row,
        )

        for var i: usize = 0; i < ms.size(); ++i {
            var *m? = ms[i]
            if m == &null || m->is_poisoned() {
                continue
            }

            var *sub? = if (subs[i] != &null) => (subs[i]) else => at_row
            self._witness_sig(k, m, sub)
        }

        for var i: usize = 0; i < row->witnesses.size(); ++i {
            var *w? = row->witnesses[i]
            if w == &null {
                continue
            }

            // An associated type's witness is an alias (or the requirement, for
            // a default): what the specialization needs is the TYPE, complete,
            // since its inline members return it by value.
            if isa<Declarations::TypeAliasDecl>(w) {
                if i < row->assoc_types.size() && row->assoc_types[i] != &null {
                    self._witness_dep(k, row->assoc_types[i])
                }

                continue
            }

            // A constructor slot is forwarded to by nothing: the bounded body
            // constructs `T(args)` itself, wherever the conformer is complete.
            if i < ms.size() && ms[i] != &null && DeclFacts::decl_is_ctor_requirement(ms[i]) {
                continue
            }

            // A native operation (the requirement itself as the witness, e.g. a
            // builtin's `==`) forwards to no decl. Its body is spelled inline
            // and calls into its by-reference parameters (Hash's `hash` on an
            // imported type or a pointer: `h.write_usize(...)`), so their
            // records are complete first.
            if DeclFacts::decl_is_requirement(w) {
                if i < ms.size() && ms[i] != &null {
                    var *sub? = if (subs[i] != &null) => (subs[i]) else => at_row
                    self._native_witness_params(k, unwrap!(ms[i]), sub)
                }

                continue
            }

            var *x? = DeclFacts::decl_extension_of(w)
            if x != &null {
                self._witness_scope(k, x)
                continue
            }

            self._admit_use(w) // an own member: its owner complete.
        }
    }

    /// `std::hash<K>` for a Kairo record K that conforms to Hash: `e` is that
    /// imported instance, which a C++ container keyed by K names as its default
    /// hasher (`unordered_map<K, V, std::hash<K>, ...>`, as the registry spells
    /// it). The primary is disabled for a type C++ knows nothing of, so this TU
    /// specializes it (WitnessPiece::std_hash) over the row's witness, pulled
    /// in here: the TU that declares the conformance is not the one that keys
    /// the map. A record that conforms structurally has no recorded row, and a
    /// nested one cannot be declared ahead of the records that hold the map;
    /// both are left to C++'s own error, as a C++ type without a hash is.
    fn _std_hash(self, prim: *Decl?, e: *InstanceEntry) {
        if e->args.size() != 1 || isa_and_present<Declarations::FunctionDecl>(prim) {
            return
        }

        var sp = DeclFacts::decl_cxx_spelling(prim)
        if !LowerTargets::is_cxx_std_hash(sp) {
            return
        }

        var *k = e->args[0]
        if is_null_addr(k) || k->is_dependent() {
            return
        }

        var *kc? = canon_unqual(
            if (k->canonical != &null) => (k->canonical) else => k,
        )

        if !isa_and_present<RecordType>(kc) {
            return
        }

        var *kd? = Speller::rep(cast<RecordType>(unwrap!(kc))->decl)
        if kd == &null || DeclFacts::decl_is_imported(kd) {
            return
        }

        var *pd? = Speller::rep(DeclFacts::decl_pattern(kd))
        if self._outermost_type(unwrap!(pd)) != pd {
            return
        }

        var *gs = unwrap!(self._cg->tu)->global_scope
        if is_null_addr(gs) {
            return
        }

        var *hd? = gs->well_known()->get(WellKnownType::Hash)
        if hd == &null {
            return
        }

        var rows: [*ConformanceRow]
        unwrap!(self._cg->instances)->rows_of(kc, &rows)
        var row: *ConformanceRow? = null
        for var i: usize = 0; i < rows.size(); ++i {
            if rows[i]->ok
                && rows[i]->iface_decl != &null
                && Speller::rep(rows[i]->iface_decl) == Speller::rep(hd) {
                row = rows[i]
                break
            }
        }

        if row == &null {
            return
        }

        if self._mode != PlanMode::Preamble && self._hidden(kd) {
            return
        }

        var own = OwnText(&self)
        self._witness_row(row)
        // Keyed with usize / isize folded, as a row's specialization is: one
        // C++ class per C++ type.
        self._spell.fold_sizes = true
        var key = LowerTargets::cxx_std_hash() + "<" + self._spell._type(
            row->conformer,
        ) + ">"
        self._spell.fold_sizes = false
        for var i: usize = 0; i < self._witnesses.size(); ++i {
            if self._witnesses[i].std_hash && self._witnesses[i].key == key {
                return
            }
        }

        var *iface? = Speller::rep(row->iface_decl)
        var fresh   = WitnessPiece()
        fresh.iface    = iface
        fresh.row      = row
        fresh.key      = key.copy()
        fresh.std_hash = true
        fresh.after.push(unwrap!(iface))
        self._witnesses.push(fresh)
        self._witness_dep(self._witnesses.size() - 1, row->conformer)
    }

    /// The rows `d` DECLARES (`class X impl I`, `extend X impl I`), where `d`
    /// is emitted: there both X and I are complete (`d` defines or extends
    /// X and names I), and a C++ host instantiating a bounded template with X
    /// finds the specialization in the header that defines X, though no Kairo
    /// instance ever paired them (§7b.6). A header leaves out a row whose X or
    /// I it does not carry: the host cannot name either.
    fn _witness_declared(self, d: *Decl) {
        var rows: [*ConformanceRow]
        unwrap!(self._cg->instances)->declared_rows(d, &rows)
        for var i: usize = 0; i < rows.size(); ++i {
            var *row = rows[i]
            if self._mode != PlanMode::Preamble {
                if self._hidden(row->iface_decl) {
                    continue
                }

                if isa_and_present<RecordType>(row->conformer)
                    && self._hidden(cast<RecordType>(unwrap!(row->conformer))->decl) {
                    continue
                }
            }

            self._witness_row(row)
        }
    }

    /// The primaries of every interface `f`'s bounds name: its template head
    /// carries their concepts (Speller::requires_clause), so its declaration
    /// needs them, not only its body. A primary record's head carries none
    /// (Speller::defers_bounds), but its member bodies still call through
    /// `I_witness<A>`, and they are written where the record is defined: in
    /// its own TU, a header has the primaries too (base/alloc.hh's
    /// __builtin_set_scoped_allocator<A impl ScopedFullAllocator> named a witness no header
    /// declared).
    fn _witness_bounds(self, f: *Decl?) {
        if f == &null {
            return
        }

        // Every head the TU writes passes here (_expand, _expand_member_sig,
        // the friends' members), so this is where its concept is asked for.
        if !self.needs_derives && Speller::names_derives(DeclFacts::decl_requires_clause(f)) {
            self.needs_derives = true
        }

        // Not in the escaping probe: its answer is what ordinary codegen puts
        // in an anonymous namespace, which no header concerns.
        var own_deferred = self._mode != PlanMode::Preamble
            && (!self._escaping_probe)
            && Speller::defers_bounds(f)
            && Speller::fid_of(f) == self._home
            && Speller::template_params(f).size() > 0
        if (!own_deferred) && (self._spell.requires_clause(f).size() == 0) {
            return
        }

        var cs: [*ConstraintExpr]
        var *x?                   = DeclFacts::decl_extension_of(f)
        if x != &null {
            Speller::impl_tests(DeclFacts::decl_requires_clause(x), &cs)
        }

        Speller::impl_tests(DeclFacts::decl_requires_clause(f), &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            var *c = cs[i]
            if is_null_addr(c->rhs)
                || c->rhs->canonical == &null
                || !isa_and_present<RecordType>(canon_unqual(c->rhs->canonical)) {
                continue
            }

            var *d? = cast<RecordType>(unwrap!(canon_unqual(c->rhs->canonical)))->decl
            if isa_and_present<Declarations::InterfaceDecl>(
                Speller::rep(DeclFacts::decl_pattern(Speller::rep(d))),
            ) {
                self._admit(d, PlanNeed::Complete)
            }
        }
    }

    /// Requirement `f`'s by-value records, as a forwarder's are. `subst` is
    /// the interface instance a specialization spells `f` through; null for
    /// a primary, whose parameters stay parameters.
    priv fn _witness_sig(self,
                         k:     usize,
                         f:     *Declarations::FunctionDecl,
                         subst: *InstanceEntry? = null) {
        self._witness_dep(k, f->return_type, subst)
        if f->panic_result != &null {
            self._witness_dep(k, f->panic_result, subst)
        }

        if f->panic_gen != &null {
            self._witness_dep(k, f->panic_gen, subst)
        }

        for var j: usize = 0; j < f->params.size(); ++j {
            var *p = f->params[j]
            if is_null_addr(p) || p->is_self {
                continue
            }

            // A parameter passed by reference (`@inout h: Hasher`) needs its
            // type declared where the concept and the witness name it.
            if p->mode != ParamMode::Value {
                self._admit_type(p->type_, PlanNeed::Fwd)
                continue
            }

            self._witness_dep(k, p->type_, subst)
        }
    }

    /// The by-reference parameters of requirement `f`, which a native
    /// witness's inline body calls members of: Complete dependencies of
    /// witness `k` (_witness_sig declares them only).
    priv fn _native_witness_params(self,
                                   k:     usize,
                                   f:     *Declarations::FunctionDecl,
                                   subst: *InstanceEntry?) {
        for var j: usize = 0; j < f->params.size(); ++j {
            var *p = f->params[j]
            if !is_null_addr(p) && !p->is_self && p->mode != ParamMode::Value {
                self._witness_dep(k, p->type_, subst)
            }
        }
    }

    /// What a by-value `t` needs defined (_value_decls) is a Complete
    /// dependency of witness `k`. An interface (the requirement's own `Self`)
    /// is spelled as Self, never laid out; an imported record is the header's.
    /// `T?` is its record to C++ (NullableTypeLowering), held by value. A
    /// parameter `subst` binds is its argument; the argument is written in
    /// the row's terms, so it is not substituted again.
    priv fn _witness_dep(self, k: usize, t: *Type?, subst: *InstanceEntry? = null) {
        if t == &null || t->canonical == &null {
            return
        }

        var *c? = canon_unqual(t->canonical)
        if isa_and_present<NullableType>(c) {
            self._admit_type(t, PlanNeed::Complete)
            self._witness_dep(k, self._nullable_record(unwrap!(c)), subst)
            return
        }

        if isa_and_present<GenericParamType>(c) {
            var *arg? = self._spell.subst_for(cast<GenericParamType>(unwrap!(c)), subst)
            if arg != &null {
                self._witness_dep(k, arg)
                return
            }
        }

        var d: *Decl? = null
        if isa_and_present<RecordType>(c) {
            d = self.layout_decl(cast<RecordType>(unwrap!(c))->decl)
            if d == &null || isa<Declarations::InterfaceDecl>(d) {
                return
            }
        } else {
            self._admit_type(t, PlanNeed::Complete)
        }

        if d != &null && !DeclFacts::decl_is_imported(d) && unwrap!(c)->is_dependent() {
            // A requirement's signature names a generic record at its own
            // parameters: `Self::Item?` is `Null<Self::Item>`, and a generic
            // interface's panic result names its parameters (Compiler/Spec/Panic.md).
            // A specialization's inline forwarder spells it at the row's
            // associated types, which C++ instantiates where the forwarder is
            // defined whenever they are concrete, and a partial
            // specialization's too (`Item = i64` over `Widen<I>`). So the
            // template is defined first; the row's associated types are deps
            // of their own. Nothing waits on a specialization, so the edge
            // closes no cycle. The primary stays a template over Self: only
            // the panic record is needed ahead of it.
            var *en? = dyn_cast_if_present<Declarations::EnumDecl>(
                Speller::rep(cast<RecordType>(unwrap!(c))->decl),
            )

            if self._witnesses[k].row == &null && (en == &null || !en->adt_explicit_tags) {
                return
            }

            self._admit(d, PlanNeed::Complete)
            self._witness_add_dep(k, self._outermost_type(d))
            var *r = cast<RecordType>(unwrap!(c))
            for var i: usize = 0; i < r->args.size(); ++i {
                self._witness_dep(k, r->args[i], subst)
            }

            return
        }

        var held: [*Decl]
        self._value_decls(t, &held)
        for var i: usize = 0; i < held.size(); ++i {
            self._witness_add_dep(k, held[i])
        }
    }

    /// Witness `k` follows tier-1 entry `d`; each dep listed once.
    priv fn _witness_add_dep(self, k: usize, d: *Decl) {
        for var i: usize = 0; i < self._witnesses[k].deps.size(); ++i {
            if self._witnesses[k].deps[i] == d {
                return
            }
        }

        self._witnesses[k].deps.push(d)
    }

    priv fn _witness_scope(self, k: usize, x: *Declarations::ExtensionDecl) {
        var s = self._scope_for(x, true)
        for var i: usize = 0; i < self._witnesses[k].scopes.size(); ++i {
            if self._witnesses[k].scopes[i] == s {
                return
            }
        }

        self._witnesses[k].scopes.push(s)
    }
}
