/// --- The Kairo Project ---------------------- Codegen/Spell/Records.k --- ///
///
///   Speller, part: records. Specializations of a generic record or
///   function and the member specializations an `extend` declares
///   (Compiler/Spec/Generics.md#member-specializations), the head and suffix
///   that name them, the spelling of a record type from its declaration,
///   owners and generic arguments, and the names of generic and pack
///   parameters.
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
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::Context::DeclContext::DeclContextKind
import AST::Context::InstantiationRegistry::{
    InstanceEntry,
    InstantiationRegistry,
}
import AST::DeclFacts
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::{
    LowerTargets,
    WellKnownType,
}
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
import AST::Node::Types::{
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    NullableType,
    PointerType,
}
import AST::ParamMode::ParamMode
import Codegen::Spell::Constraints
import Codegen::Spell::Facts
import Codegen::Spell::Scopes
import Codegen::Spell::Spell::{
    Speller,
    vis_priv,
    vis_prot,
}
import Codegen::Spell::Types
import Support::NullAddr::is_null_addr

/// Whose heap `@cxx::new` / `@cxx::delete` of a type use (Speller::cxx_heap).
pub enum CxxHeap derives u8 {
    Cxx = 0,  ///< C++'s own expression, as written.
    Kairo,    ///< The global allocator, through LowerTargets::cxx_heap.
    Instance, ///< The instance's answer, LowerTargets::cxx_heap_mem.
}

extend Speller {
    /// # C++'s new and delete of a Kairo record

    /// `d` is of a kind C++-facing text gives allocation operators
    /// (InterfaceEmitter::_cxx_alloc_ops): a class, a struct, an ADT enum.
    static fn is_alloc_record(d: *Decl?) -> bool {
        var *en? = dyn_cast_if_present<Declarations::EnumDecl>(d)
        return isa_and_present<Declarations::ClassDecl>(d)
            || isa_and_present<Declarations::StructDecl>(d)
            || (en != &null && en->is_adt)
    }

    /// `d` is a coroutine promise with an allocation failure hook
    /// (DeclFacts::fn_is_alloc_failure_hook). Its `operator new` must be
    /// declared non-throwing, which the throwing forms are in effect: they
    /// crash on exhaustion and never throw.
    static fn is_nothrow_alloc_promise(d: *Decl?) -> bool {
        var *cd? = dyn_cast_if_present<Declarations::ClassDecl>(
            Speller::rep(DeclFacts::decl_pattern(Speller::rep(d))),
        )

        if cd == &null {
            return false
        }

        for var i: usize = 0; i < cd->methods.size(); ++i {
            if DeclFacts::fn_is_alloc_failure_hook(cd->methods[i]) {
                return true
            }
        }

        return false
    }

    /// A variable template's specialization for the Kairo type `d` can be
    /// written at global scope: a type in a function has no name there, and
    /// one nested in a generic or specialized record is a member of a
    /// template, which no specialization's pattern can deduce. Those keep
    /// the primary's answer.
    static fn global_nameable(d: *Decl) -> bool {
        if DeclFacts::decl_is_imported(d) {
            return false
        }

        if Speller::in_function_scope(d) {
            return false
        }

        var *dc? = d->semantic_dc
        while dc != &null && dc->is_type_scope() {
            var *o? = dc->dc_owner
            if o == &null
                || DeclFacts::decl_generic_params(o).size() > 0
                || Speller::is_record_spec(o) {
                return false
            }

            dc = dc->dc_parent
        }

        return true
    }

    /// Record `d0` has allocation operators in C++-facing text and none in
    /// a module's own object, so `@cxx::new` / `@cxx::delete` of it must
    /// name the allocator those operators use, or the block C++ frees is
    /// not from the heap it is given back to. Not a class with a virtual
    /// destructor: it has them in both (InterfaceEmitter::_cxx_alloc_here),
    /// and its `delete` must run the deleting destructor.
    ///
    /// shortcut: a record global scope cannot name (local, nested in a
    /// generic one, or `priv` / `prot` in its owner) stays on C++'s heap on
    /// both Kairo sides, since a generic body's instance could not be told
    /// about it; a mark in the record's own body would lift that.
    fn takes_cxx_heap(self, d0: *Decl?) -> bool {
        var *d? = Speller::rep(DeclFacts::decl_pattern(Speller::rep(d0)))
        if d == &null
            || !Speller::is_alloc_record(d)
            || DeclFacts::decl_ffi_tag_target(d) != &null
            || !Speller::global_nameable(unwrap!(d))
            || Speller::has_virtual_dtor(d, 0, true) {
            return false
        }

        return self.vis_nameable(d)
    }

    /// C++ lets a line outside every record write `d`: neither it nor a type
    /// it is nested in is `priv` or `prot` in its owner
    fn vis_nameable(self, d: *Decl?) -> bool {
        var *m?  = d
        var *dc? = if (d != &null) => (d->semantic_dc) else => &null
        while dc != &null && dc->is_type_scope() {
            var v = self.written_vis(m)
            if v == vis_priv() || v == vis_prot() {
                return false
            }

            m  = dc->dc_owner
            dc = dc->dc_parent
        }

        return true
    }

    /// vis_nameable of every record and enum `t` names
    fn type_vis_nameable(self, t: *Type?) -> bool {
        var ds: [*Decl?]
        Speller::templates_named(t, &ds, 0)
        for var i: usize = 0; i < ds.size(); ++i {
            if !self.vis_nameable(ds[i]) {
                return false
            }
        }

        return true
    }

    /// The record templates `t` names at any depth, into `out`: a record's
    /// own, its outer's and its arguments', through a qualifier, a pointer,
    /// an array's element, a function pointer's signature and a `T?`'s
    /// record. A canonical tuple or `[T]` is its builtin record, so it is
    /// a record here too, and so is an enum
    static fn templates_named(t: *Type?, out: *[*Decl?], depth: u32) {
        if t == &null || depth > 32 {
            return
        }

        var *c? = t->canonical
        if c == &null {
            c = t
        }

        match c->kind {
            case TypeKind::RecordType {
                var *r = cast<RecordType>(c)
                out->push(Speller::template_of(r->decl))
                Speller::templates_named(r->outer, out, depth + 1)
                for var i: usize = 0; i < r->args.size(); ++i {
                    Speller::templates_named(*r->args.get(i), out, depth + 1)
                }
            } case TypeKind::QualifiedType {
                Speller::templates_named(
                    cast<QualifiedType>(c)->inner,
                    out,
                    depth + 1,
                )
            } case TypeKind::PointerType {
                Speller::templates_named(
                    cast<PointerType>(c)->pointee,
                    out,
                    depth + 1,
                )
            } case TypeKind::NullableType {
                var *nt = cast<NullableType>(c)
                Speller::templates_named(
                    if (nt->lowered != &null) => (nt->lowered) else => nt->inner,
                    out,
                    depth + 1,
                )
            } case TypeKind::FixedArrayType {
                Speller::templates_named(
                    cast<FixedArrayType>(c)->element,
                    out,
                    depth + 1,
                )
            } case TypeKind::FunctionPointerType {
                var *f = cast<FunctionPointerType>(c)
                for var i: usize = 0; i < f->params.size(); ++i {
                    Speller::templates_named(f->params[i], out, depth + 1)
                }

                Speller::templates_named(f->return_type, out, depth + 1)
            }
            default { }
        }
    }

    /// Whose heap `@cxx::new` / `@cxx::delete` of a `t` use. A null `t` is
    /// one Sema left to the instance.
    fn cxx_heap(self, t: *Type?) -> CxxHeap {
        if t == &null {
            return CxxHeap::Instance
        }

        var *c? = canon_unqual(
            if (t->canonical != &null) => (t->canonical) else => t,
        )

        if isa_and_present<NullableType>(c) {
            c = cast<NullableType>(unwrap!(c))->lowered
        }

        if isa_and_present<RecordType>(c) {
            return if (self.takes_cxx_heap(cast<RecordType>(unwrap!(c))->decl)) => (CxxHeap::Kairo)
                   else => CxxHeap::Cxx
        }

        // an array's or a pointer's storage is C++'s, whatever it holds
        if c == &null
            || isa<FixedArrayType>(c)
            || isa<PointerType>(c)
            || !unwrap!(c)->is_dependent() {
            return CxxHeap::Cxx
        }

        return CxxHeap::Instance
    }

    /// What a pointer of type `t` points at, through a reference and a
    /// nullable pointer; null when `t` is not known to be one.
    static fn pointee_of(t: *Type?) -> *Type? {
        var *c? = Speller::strip_ref(t)
        if isa_and_present<NullableType>(c) {
            c = canon_unqual(cast<NullableType>(unwrap!(c))->inner)
        }

        if !isa_and_present<PointerType>(c) {
            return &null
        }

        return canon_unqual(cast<PointerType>(unwrap!(c))->pointee)
    }

    /// # Specializations of a generic record

    /// `d` is a registered explicit or partial specialization of a record
    /// (TypeResolve sets `instantiated_from` to the primary). A function's
    /// is `is_fn_spec`.
    static fn is_record_spec(d: *Decl?) -> bool {
        if d == &null
            || !(isa<Declarations::ClassDecl>(d)
                || isa<Declarations::StructDecl>(d)
                || isa<Declarations::UnionDecl>(d)) {
            return false
        }

        var k = DeclFacts::decl_spec_kind(d)
        if k != Declarations::SpecKind::Explicit && k != Declarations::SpecKind::Partial {
            return false
        }

        return DeclFacts::decl_instantiated_from(d) != &null
    }

    /// The declaration whose fields a value of record `d0` has, in layout
    /// order: `d0` itself, and for an instance the partial specialization
    /// the registry selected for it (InstanceEntry::pattern, the body Sema
    /// typed the instance against), else its primary. An instance's own
    /// node declares no field, and the primary of a partial's instance
    /// declares other ones (`Store<*i64> { wide: p }` names a field only
    /// the partial has). EmitIR writes an initializer's fields in this
    /// order, and LowerSynth compares the order they are written in with
    /// it.
    pub static fn layout_of(d0: *Decl?, reg: *InstantiationRegistry?) -> *Decl? {
        var *d? = Speller::rep(d0)
        if !DeclFacts::decl_is_instance(d) {
            return d
        }

        var *pat? = if (reg != &null) => (reg->pattern_of(d, &null)) else => &null
        if pat != &null {
            return Speller::rep(pat)
        }

        return Speller::rep(DeclFacts::decl_pattern(d))
    }

    /// The declaration Sema checks a value of record type `t` against:
    /// layout_of, and for a dependent `F<*T>` the partial its arguments
    /// already select. What reads an initializer's fields against a record
    /// asks this one: a field only the partial has is not in the primary.
    pub static fn checked_layout(t: *RecordType, reg: *InstantiationRegistry?) -> *Decl? {
        var binds: [*Type?]
        var *part? = if (reg != &null) => (reg->partial_of_use(t, &binds)) else => &null
        return if (part != &null) => (Speller::rep(part)) else => Speller::layout_of(t->decl, reg)
    }

    /// The primary record of `d0`'s layout_of: layout_of gives the primary,
    /// or the partial already selected for dependent arguments, and the
    /// specializations hang off the primary.
    pub static fn primary_layout(d0: *Decl?, reg: *InstantiationRegistry?) -> *Decl? {
        var *prim? = Speller::layout_of(d0, reg)
        var k      = DeclFacts::decl_spec_kind(prim)
        if k == Declarations::SpecKind::Partial || k == Declarations::SpecKind::Explicit {
            prim = DeclFacts::decl_instantiated_from(prim)
        }

        return prim
    }

    /// The record type `t` is when only its instances say which declaration
    /// serves them, else null.
    pub static fn dependent_record(t: *Type?) -> *RecordType? {
        if t == &null {
            return &null
        }

        var *c? = canon_unqual(if (unwrap!(t)->canonical != &null) => (unwrap!(t)->canonical) else => t)
        var *rt? = dyn_cast_if_present<RecordType>(c)
        if rt == &null || !(rt->is_dependent() || rt->is_instantiation_dependent()) {
            return &null
        }

        return rt
    }

    /// The declarations that can serve an instance of dependent record type
    /// `t` (declarations). Empty for another type.
    pub static fn serving(t: *Type?, reg: *InstantiationRegistry?) -> [*Decl] {
        var *rt? = Speller::dependent_record(t)
        if rt == &null {
            var none: [*Decl]
            return none
        }

        return Speller::declarations(rt->decl, reg)
    }

    /// The generic record `d` is a declaration of: its primary, then every
    /// specialization, all of one module, so whoever sees one sees all, and
    /// registered before any body is typed. For a record nested in another
    /// also the one of its name in each other declaration of its owner.
    /// `d` alone when it has none.
    pub static fn declarations(d: *Decl?, reg: *InstantiationRegistry?) -> [*Decl] {
        var out: [*Decl]
        if reg == &null {
            return out
        }

        var *prim? = Speller::primary_layout(d, reg)
        if prim == &null {
            return out
        }

        out.push(unwrap!(prim))
        reg->specs_of(prim, &out)
        var *owner? = Speller::rep(DeclFacts::decl_type_owner(d))
        if owner == &null {
            return out
        }

        var os = Speller::declarations(owner, reg)
        for var i: usize = 0; i < os.size() && os.size() > 1; ++i {
            var *dc? = Speller::dc_of(os[i])
            if dc == &null || os[i] == owner {
                continue
            }

            for var j: usize = 0; j < dc->dc_decls.size(); ++j {
                var *n = *dc->dc_decls.get(j)
                if !is_null_addr(n)
                    && Speller::braces_record(n)
                    && DeclFacts::decl_name(n) == DeclFacts::decl_name(d) {
                    out.push(n)
                }
            }
        }

        return out
    }

    /// `t` is a dependent record type, and some of the declarations that
    /// can serve it keep a field unset (DeclFacts::record_keeps_unset), some
    /// not: only the first have the reserved constructor. Which one serves an
    /// instance is C++'s pick at instantiation, so a body written for every
    /// instance asks the class (`requires { typename X::__kairo_unset; }`).
    pub static fn dependent_unset(t: *Type?, reg: *InstantiationRegistry?) -> bool {
        var ds = Speller::serving(t, reg)
        for var i: usize = 1; i < ds.size(); ++i {
            if DeclFacts::record_keeps_unset(ds[i]) != DeclFacts::record_keeps_unset(
                ds[0],
            ) {
                return true
            }
        }

        return false
    }

    /// Braces build record `d` through its memberwise constructor, so its
    /// class is no C++ aggregate: a struct that declares a constructor, or a
    /// record that keeps a field unset.
    pub static fn braces_call(d: *Decl?) -> bool {
        return isa_and_present<Declarations::StructDecl>(d) && DeclFacts::record_declares_ctor(d)
            || DeclFacts::record_keeps_unset(d)
    }

    /// Braces on dependent type `t` are written for a class that is an
    /// aggregate at one instance and built through its memberwise constructor
    /// (braces_call) at another, or has that constructor in another order:
    /// the body asks the class at each instance (asked_head).
    pub static fn braces_ask(t: *Type?, reg: *InstantiationRegistry?) -> bool {
        var ds = Speller::serving(t, reg)
        for var i: usize = 0; i < ds.size() && ds.size() > 1; ++i {
            if Speller::braces_call(ds[i]) {
                return true
            }
        }

        return false
    }

    /// The class of `d`, which has a memberwise constructor, also takes its
    /// values by field name: a generic body may build it (braces_ask).
    pub static fn slots_named(d: *Decl?, reg: *InstantiationRegistry?) -> bool {
        return Speller::braces_call(d) && Speller::declarations(d, reg).size() > 1
    }

    /// A struct or a class.
    priv static fn braces_record(d: *Decl?) -> bool {
        return isa_and_present<Declarations::StructDecl>(d)
            || isa_and_present<Declarations::ClassDecl>(d)
    }

    /// `d` is a full specialization of a generic function (`fn <> p<i32>`)
    /// paired with its primary (RedeclMerge sets `instantiated_from`): C++'s
    /// explicit specialization `template <> R p<int>(...)` of that primary,
    /// so a call of the primary at those arguments runs its body.
    static fn is_fn_spec(d: *Decl?) -> bool {
        if d == &null || !isa<Declarations::FunctionDecl>(d) {
            return false
        }

        return DeclFacts::decl_spec_kind(d) == Declarations::SpecKind::Explicit
            && DeclFacts::decl_instantiated_from(d) != &null
            && cast<Declarations::FunctionDecl>(d)->member_spec_of == &null
    }

    /// Every paired specialization of generic function `prim0`, appended
    /// to `out` in declaration order. A specialization lives in its
    /// primary's scope (RedeclMerge pairs within one scope), so that scope's
    /// declarations are all there is to read.
    /// With `reg`, those written in another module than the primary's too
    /// (InstantiationRegistry::register_fn_spec), after the scope's own.
    pub static fn fn_specs_of(prim0: *Decl?, out: *[*Decl], reg: *InstantiationRegistry? = null) {
        var *prim? = Speller::rep(prim0)
        if prim == &null || !isa<Declarations::FunctionDecl>(prim) || prim->semantic_dc == &null {
            return
        }

        if DeclFacts::decl_generic_params(prim).size() == 0 {
            return
        }

        // A member's scope lists it among its owner's methods.
        var *ext? = DeclFacts::decl_extension_of(prim)
        var own: *Decl? = if (ext != &null) => ext
                          else => unwrap!(prim->semantic_dc)->dc_owner
        if own != &null && isa<Declarations::ExtensionDecl>(own) {
            var *ms = &cast<Declarations::ExtensionDecl>(own)->methods
            for var i: usize = 0; i < ms->size(); ++i {
                Speller::_fn_spec_in(((*ms)[i]), prim, out)
            }

            return
        }

        if own != &null && isa<Declarations::ClassDecl>(own) {
            var *ms = &cast<Declarations::ClassDecl>(own)->methods
            for var i: usize = 0; i < ms->size(); ++i {
                Speller::_fn_spec_in(((*ms)[i]), prim, out)
            }

            return
        }

        if own != &null && isa<Declarations::StructDecl>(own) {
            var *ms = &cast<Declarations::StructDecl>(own)->methods
            for var i: usize = 0; i < ms->size(); ++i {
                Speller::_fn_spec_in(((*ms)[i]), prim, out)
            }

            return
        }

        var *dc? = prim->semantic_dc
        for var i: usize = 0; i < unwrap!(dc)->dc_decls.size(); ++i {
            Speller::_fn_spec_in(*unwrap!(dc)->dc_decls.get(i), prim, out)
        }

        if reg == &null {
            return
        }

        var all: [*Decl]
        reg->fn_specs_of(prim, &all)
        for var i: usize = 0; i < all.size(); ++i {
            if Speller::is_fn_spec(all[i]) {
                out->push(all[i])
            }
        }
    }

    /// An extension member that specializes a class-body method
    /// (FunctionDecl::member_spec_of): an ordinary member of its extension's
    /// scope struct, under a name of its own, which the method's own body
    /// calls for the arguments it covers (EmitIR::_member_spec_dispatch).
    static fn is_member_spec(d: *Decl) -> bool {
        var *f? = dyn_cast<Declarations::FunctionDecl>(d)
        return f != &null && f->member_spec_of != &null
    }

    /// The member specializations of class method `m0` the build knows
    /// (InstantiationRegistry::register_fn_spec), in registration order;
    /// with `poisoned`, the ones an error was reported at too
    pub static fn member_specs_of(m0:       *Decl,
                                  out:      *[*Decl],
                                  reg:      *InstantiationRegistry?,
                                  poisoned: bool = false) {
        var *m? = Speller::rep(m0)
        if m == &null || reg == &null {
            return
        }

        var all: [*Decl]
        reg->fn_specs_of(m, &all)
        for var i: usize = 0; i < all.size(); ++i {
            if Speller::is_member_spec(all[i]) && (poisoned || !all[i]->is_poisoned()) {
                out->push(all[i])
            }
        }
    }

    /// Class method `m` has a body nowhere but has member specializations:
    /// its definition is their dispatch alone
    /// (EmitIR::_member_spec_dispatch), and an argument list none covers is
    /// refused there.
    static fn dispatch_only(m: *Declarations::FunctionDecl, reg: *InstantiationRegistry?) -> bool {
        if m->has_body() || m->is_poisoned() || m->has_definition() {
            return false
        }

        var specs: [*Decl]
        Speller::member_specs_of(m, &specs, reg)
        return !specs.is_empty()
    }

    /// `d`, or each declaration a visibility group or `eval` block of it
    /// holds, when it is a specialization of `prim`.
    priv static fn _fn_spec_in(d: *Decl?, prim: *Decl, out: *[*Decl]) {
        if d == &null {
            return
        }

        if isa<Declarations::VisibilityGroupDecl>(d) {
            var *g = cast<Declarations::VisibilityGroupDecl>(d)
            for var i: usize = 0; i < g->members.size(); ++i {
                Speller::_fn_spec_in(g->members[i], prim, out)
            }

            return
        }

        if isa<Declarations::EvalBlockDecl>(d) {
            var *b = cast<Declarations::EvalBlockDecl>(d)
            for var i: usize = 0; i < b->body.size(); ++i {
                Speller::_fn_spec_in(b->body[i], prim, out)
            }

            return
        }

        if d->is_poisoned() || !Speller::is_fn_spec(d) {
            return
        }

        if Speller::rep(DeclFacts::decl_instantiated_from(d)) == prim {
            out->push(d)
        }
    }

    /// The specialization of `prim` at canonical `args`, or null: its
    /// instance is the specialization's body, so no explicit instantiation
    /// of the primary is written for it. `members`: a class method's member
    /// specializations count too, which fixes the method's arguments only,
    /// so it is exact only for a method of a class that is not generic.
    pub static fn fn_spec_for(prim:    *Decl?,
                              args:    *[*Type],
                              reg:     *InstantiationRegistry? = null,
                              members: bool                    = false) -> *Decl? {
        var specs: [*Decl]
        Speller::fn_specs_of(prim, &specs, reg)
        if members && prim != &null {
            Speller::member_specs_of(unwrap!(prim), &specs, reg)
        }

        for var i: usize = 0; i < specs.size(); ++i {
            var sargs = DeclFacts::decl_spec_args(specs[i])
            if sargs.size() != args->size() {
                continue
            }

            var same = true
            for var k: usize = 0; k < sargs.size(); ++k {
                if is_null_addr(sargs[k]) || sargs[k]->canonical != (*args)[k] {
                    same = false
                    break
                }
            }

            if same {
                return specs[i]
            }
        }

        return &null
    }

    /// The specialization whose body the use of generic `f` through instance
    /// `inst` runs, or null for `f`'s own. `known` is cleared when it may be
    /// one of several: `inst` is null (the use is no call) or its arguments
    /// are a generic body's own, and `f` has specializations. Those of a file
    /// this one's imports do not reach are not paired yet
    /// (SemaContext::spec_named_unreached), so the caller asks for them.
    pub static fn served_spec(f:     *Decl,
                              inst:  *InstanceEntry?,
                              reg:   *InstantiationRegistry?,
                              known: *bool) -> *Decl? {
        var *prim? = Speller::rep(f)
        var exact  = inst != &null && Speller::rep(unwrap!(inst)->primary) == prim
        for var i: usize = 0; exact && i < unwrap!(inst)->args.size(); ++i {
            var *a? = unwrap!(inst)->args[i]
            exact = a != &null && !a->is_dependent()
        }

        if exact {
            return Speller::fn_spec_for(prim, &unwrap!(inst)->args, reg, true)
        }

        var specs: [*Decl]
        Speller::fn_specs_of(prim, &specs, reg)
        if prim != &null {
            Speller::member_specs_of(unwrap!(prim), &specs, reg)
        }

        if !specs.is_empty() {
            *known = false
        }

        return &null
    }

    /// The head of a record's own declaration and definition: an explicit
    /// specialization's `template <>`, else template_head. Not for an
    /// out-of-line MEMBER of one: [temp.expl.spec]/5 writes those with no
    /// `template <>` at all, and owner_template_head's template_head gives
    /// exactly that, since an explicit spec has no parameters.
    fn record_head(self, d: *Decl?) -> string {
        if Speller::is_record_spec(d)
            && DeclFacts::decl_spec_kind(d) == Declarations::SpecKind::Explicit {
            return "template <> " + self.requires_clause(d)
        }

        return self.template_head(d)
    }

    /// `<P*>` / `<bool>`: a specialization's pattern, the arguments it
    /// specializes the primary at, with a partial's own parameters by name.
    /// "" for anything that is not a record spec. Appended to the leaf
    /// wherever the spec itself is named (its declarations and the
    /// qualifier of its out-of-line members), because C++ has no other way
    /// to say which specialization of `Store` is meant.
    fn spec_suffix(self, d: *Decl?) -> string {
        if !Speller::is_record_spec(d) && !Speller::is_fn_spec(d) {
            // a record's void form is a partial specialization at its own
            // parameters; a function's is an overload
            var fun = isa_and_present<Declarations::FunctionDecl>(d)
            return if (!fun && self.in_void_form(d) != 0) => (self.own_args(d)) else => ""
        }

        var sargs         = DeclFacts::decl_spec_args(d)
        var args: [*Type]
        for var i: usize = 0; i < sargs.size(); ++i {
            if is_null_addr(sargs[i]) || sargs[i]->canonical == &null {
                kairo::std::ice_fail(
                    "CXXSpell: a specialization's pattern reached codegen unresolved",
                )
            }

            args.push(unwrap!(sargs[i]->canonical))
        }

        // C++ matches an argument against the pattern: `*P` is `P*`
        var off = self.void_names_off
        self.void_names_off = true
        var s = self.args_of(args, DeclFacts::decl_instantiated_from(d))
        self.void_names_off = off
        return s
    }

    /// One segment of an out-of-line member's qualifier: the leaf, then a
    /// specialization's pattern or a generic owner's own parameters as its
    /// arguments (`Store<P*>`, `Store<bool>`, `Box<T>`).
    fn owner_segment(self, d: *Decl) -> string {
        var s = self.leaf(d)
        if Speller::is_record_spec(d) {
            return s + self.spec_suffix(d)
        }

        return s + self.own_args(d)
    }

    /// `<T, Ts...>`: generic record `d`'s own parameters as its arguments,
    /// or "".
    fn own_args(self, d: *Decl?) -> string {
        var gps = DeclFacts::decl_generic_params(d)
        if gps.size() == 0 {
            return ""
        }

        var s = "<"
        for var j: usize = 0; j < gps.size(); ++j {
            if j > 0 {
                s += ", "
            }

            s += self.tok_name(gps[j]->name, Speller::fid_of(d))
            if gps[j]->is_pack {
                s += "..."
            }
        }

        return s + ">"
    }

    /// `template <class T>` for each generic owner of `owner`, outermost
    /// first: the head of an out-of-line member's definition.
    fn owner_template_head(self, owner: *Decl?) -> string {
        var chain = self.owner_chain(unwrap!(owner))
        var s     = ""
        for var i: usize = 0; i < chain.size(); ++i {
            s += self.template_head(chain[i])
        }

        return s
    }

    /// `Outer<T>::Inner<U>`, each generic owner with its own parameters as
    /// its arguments (owner_segment): an out-of-line member's qualifier,
    /// relative to the outermost record's namespace wrapper.
    fn owner_qual(self, owner: *Decl?) -> string {
        var chain = self.owner_chain(unwrap!(owner))
        var s     = ""
        for var i: usize = 0; i < chain.size(); ++i {
            if i > 0 {
                s += "::"
            }

            s += self.owner_segment(chain[i])
        }

        return s
    }

    /// Type owners from outermost to `owner` inclusive.
    fn owner_chain(self, owner: *Decl) -> [*Decl] {
        var rev = llvm::SmallVector<*Decl, 2>()
        rev.push_back(unwrap!(Speller::rep(owner)))
        var *dc? = owner->semantic_dc
        while dc != &null && dc->is_type_scope() && dc->dc_kind != DeclContextKind::Extension {
            rev.push_back(unwrap!(Speller::rep(dc->dc_owner)))
            dc = dc->dc_parent
        }

        var out: [*Decl]
        for var i: usize = 0; i < rev.size(); ++i {
            out.push(rev[rev.size() - 1 - i])
        }

        return out
    }

    /// # internals

    prot fn _join(self, ty: string, const name: string) -> string {
        if name.size() == 0 {
            return ty
        }

        // A declarator that starts with `*`/`&`/`(` binds without a space.
        var c = name.data()[0]
        if c == ('*' as u8) || c == ('&' as u8) || c == ('(' as u8) || c == ('[' as u8) {
            return ty + name
        }

        return ty + " " + name
    }

    /// `r`'s arguments are exactly `iface`'s own parameters, in order (an
    /// interface's, or an extension block's, Speller::_ext_instance_suffix).
    prot fn _own_args(self, r: *RecordType, iface: *Decl?) -> bool {
        var gps = DeclFacts::decl_generic_params(iface)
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

            if Speller::rep(g->owner) != iface {
                return false
            }
        }

        return true
    }

    prot fn _record(self, r: *RecordType, subst: *InstanceEntry?, scope: *Decl?) -> string {
        var *d? = r->decl
        if d == &null {
            kairo::std::ice_fail("CXXSpell: RecordType with no decl")
        }

        if isa<Declarations::InterfaceDecl>(d) {
            var mine = self.self_iface != &null
                && Speller::rep(DeclFacts::decl_pattern(Speller::rep(d))) == self.self_iface
            // Self is `I` bare, or in a GENERIC interface `I<T...>` over its
            // own parameters (TypeResolve::_self_record), unsubstituted
            // here, the member's substitution applying only below it.
            if mine && (r->args.size() == 0 || self._own_args(r, self.self_iface)) {
                return self.self_spelling.copy()
            }

            self._ice(
                d->range,
                "CXXSpell: an interface has no C++ type; only its Self inside a witness is spelled",
            )
        }

        if DeclFacts::decl_is_imported(d) {
            // A tag hidden by an ordinary name (`struct timezone` beside
            // `extern long timezone`): bare `::timezone` is the variable in
            // C++, so the type is only reachable elaborated.
            var kw = DeclFacts::decl_ffi_tag_keyword(d)
            if kw.size() > 0 {
                return kw + " " + DeclFacts::decl_cxx_spelling(d)
            }

            // The PRIMARY over arguments (`array<T, 4>` in a generic
            // signature, dependent so never filled) is the template's name
            // and the arguments as Kairo spells them; the name alone was
            // `::std::array`, a template used without arguments. A filled
            // instance's spelling already carries its own.
            if r->args.size() > 0 && !DeclFacts::decl_is_instance(d) {
                // A defaulted parameter whose default names a param still
                // unplaced (`vector<T>`'s `allocator<T>` in a generic
                // body) is held by the primary's OWN param as a stand-in
                // (GenericArgs). That param is clang's and has no Kairo
                // name; every param after it is defaulted too, so stop
                // there and let C++ apply its defaults itself.
                var v: [*Type]
                for var i: usize = 0; i < r->args.size(); ++i {
                    var *g? = dyn_cast_if_present<GenericParamType>(
                        canon_unqual(r->args[i]),
                    )

                    if g != &null
                        && g->owner != &null
                        && Speller::rep(g->owner) == Speller::rep(d) {
                        break
                    }

                    // A parameter of a generic ALIAS (`BoxA(x)` over
                    // `template <class T> using BoxA = Box<T>`, no explicit
                    // arguments) is the alias's pattern, never in scope in
                    // an emitted body: spelling it gave `Box<T>` with an
                    // undeclared T (`LockGuard(self._mu)` in the compiler's own source).
                    // The name alone leaves the arguments to clang's
                    // deduction, as for the template itself.
                    if g != &null
                        && g->owner != &null
                        && isa_and_present<Declarations::TypeAliasDecl>(
                            Speller::rep(g->owner),
                        ) {
                        v.clear()
                        break
                    }

                    v.push(r->args[i])
                }

                if v.size() == 0 {
                    return DeclFacts::decl_cxx_spelling(d)
                }

                return DeclFacts::decl_cxx_spelling(d) + self.args_str(
                    v,
                    subst,
                    scope,
                    true,
                    Speller::pack_start(d),
                )
            }

            return DeclFacts::decl_cxx_spelling(d)
        }

        // A panic result whose set names a type parameter (a generic body,
        // Compiler/Spec/Panic.md#generic-bodies): C++ orders the set at each instance through the
        // sorting alias, so the template's result and a concrete caller's
        // `Panic<T, A, B>` are one type however the parameters land.
        if self._dependent_panic_set(r) {
            var s = "::" + LowerTargets::panic_set_alias() + "<" + self.qual_name(
                Speller::rep(d),
            )

            for var i: usize = 0; i < r->args.size(); ++i {
                s += ", " + self.type_arg(r->args[i], d, i, subst, scope)
            }

            return s + ">"
        }

        // An instance shell names its PRIMARY plus the registry's args.
        if DeclFacts::decl_is_instance(d) {
            var *e? = unwrap!(self._cg->instances)->entry_of(d)
            if e == &null {
                self._ice(
                    d->range,
                    "CXXSpell: instance shell with no registry entry",
                )
            }

            return self._record_name(
                unwrap!(e)->primary,
                self.args_str(
                    unwrap!(e)->args,
                    subst,
                    scope,
                    false,
                    Speller::pack_start(unwrap!(e)->primary),
                    unwrap!(e)->primary,
                ),
                scope,
            )
        }

        var targs = ""
        if r->args.size() > 0 {
            var v: [*Type]
            for var i: usize = 0; i < r->args.size(); ++i {
                v.push(r->args[i])
            }

            targs = self.args_str(
                v,
                subst,
                scope,
                false,
                Speller::pack_start(d),
                d,
            )
        }

        // `L<i32>::P`: the member of the enclosing instance, spelled
        // through it: `::ns::L<int>::P`, or `typename ::ns::L<T>::P` while
        // the instance is dependent.
        if r->outer != &null {
            var oq  = self._type(r->outer, subst, scope)
            var dep = self.names_dependent(r->outer)
            return Speller::_member_type(oq, dep, self.leaf(d), targs)
        }

        return self._record_name(d, targs, scope)
    }

    /// `r` is the Panic lang item (a type-id-tagged ADT), or the handle of a
    /// generator that may panic (`PanicYield<T, E...>`, whose set is ordered
    /// as a Panic result's), with an element past its value type that names
    /// a type parameter.
    priv fn _dependent_panic_set(self, r: *RecordType) -> bool {
        if r->args.size() < 2 {
            return false
        }

        var *en? = dyn_cast_if_present<Declarations::EnumDecl>(
            Speller::rep(r->decl),
        )

        var panic_adt = en != &null
            && en->adt_explicit_tags
            && DeclFacts::adt_pack_param(en) != usize::MAX
        if !panic_adt && !self._is_gen_handle(r) {
            return false
        }

        // A set that is only the pack the record's own parameter list ends in
        // (the handle's `E...` in its body, a conversion that deduces it) is
        // the set an instance was formed with, in order already; the sorting
        // alias would make it a context C++ cannot deduce from.
        if r->args.size() == 2 && self._is_pack_param(r->args[1]) {
            return false
        }

        for var i: usize = 1; i < r->args.size(); ++i {
            var *a = r->args[i]
            if !is_null_addr(a) && (a->is_dependent() || a->is_instantiation_dependent()) {
                return true
            }
        }

        return false
    }

    /// `t` is a pack parameter, not yet expanded to its elements.
    priv fn _is_pack_param(self, t: *Type?) -> bool {
        if t == &null || t->canonical == &null {
            return false
        }

        var *g? = dyn_cast_if_present<GenericParamType>(t->canonical)
        return g != &null && g->is_pack
    }

    /// `r` is the PanicYield lang item.
    priv fn _is_gen_handle(self, r: *RecordType) -> bool {
        if self._cg->tu == &null || is_null_addr(unwrap!(self._cg->tu)->global_scope) {
            return false
        }

        return DeclFacts::is_lang_record(
            unwrap!(self._cg->tu)->global_scope->well_known(),
            r,
            WellKnownType::PanicYield,
        )
    }

    /// A record's name with its own template arguments `targs` ("" for
    /// none). A type nested in a class template cannot be qualified the way
    /// qual_name does it: `::ns::L::P` names the template `L` without
    /// arguments, which C++ rejects. So, in order:
    ///   - inside the owner's own body (`scope`), the leaf: the owner's
    ///     scope is in force there, and its injected class name stands for
    ///     the current instantiation;
    ///   - any other place under a generic owner, the member of the owner
    ///     spelled with its own parameters, `typename ::ns::L<K>::P`: what
    ///     an out-of-line member's return type and body need, and valid
    ///     anywhere inside the owner's template;
    ///   - everything else, the plain qualified name.
    /// Outside the owner's template the second form names parameters that
    /// are not in scope. That is unreachable from correct input only once
    /// Sema keeps the owner's arguments on a nested type (`L<i32>::P`
    /// canonicalizes to the pattern's `P`), and the qualified form
    /// would be just as wrong there.
    ///
    /// A specialization named with no arguments (`Self` in `class <> Box<i32>`,
    /// whose type is the specialization itself) takes its pattern as its
    /// list: `::ns::Box` alone names the primary template.
    priv fn _record_name(self, d_in: *Decl?, const targs_in: string, scope: *Decl?) -> string {
        var targs = if (targs_in.size() == 0 && Speller::is_record_spec(d_in)) => (self.spec_suffix(
                        d_in,
                    ))
                    else => targs_in.copy()
        if Speller::in_function_scope(d_in) {
            return self.leaf(d_in) + targs
        }

        var *d?   = Speller::rep(d_in)
        var *own? = self._record_owner(d)
        if own == &null {
            return self.qual_name(d) + targs
        }

        if scope != &null {
            var *sc? = Speller::rep(scope)
            if sc == own || sc == d {
                return self.leaf(d) + targs
            }
        }

        var q = self._generic_owner_qual(d)
        if q.size() == 0 {
            return self.qual_name(d) + targs
        }

        return Speller::_member_type(q, true, self.leaf(d), targs)
    }

    /// The record `d` is a member of, or null at namespace scope. An
    /// extension is not an owner here: it opens no C++ class scope a nested
    /// type could live in.
    prot fn _record_owner(self, d: *Decl?) -> *Decl? {
        var *dc? = self._home_dc(unwrap!(d))
        if dc == &null || !dc->is_type_scope() || dc->dc_kind == DeclContextKind::Extension {
            return &null
        }

        return Speller::rep(dc->dc_owner)
    }

    /// `::ns::L<K>::Q`: `d`'s owners, each generic one spelled with its own
    /// parameters and a specialization with its pattern (owner_segment), i.e.
    /// the owner chain as its own body sees it; "" when no owner is generic
    /// or a specialization, because then qual_name is already a complete
    /// name. A generic owner past a generic one is a member template of a
    /// dependent type and takes `template`, as dependent_member_type spells
    /// it.
    prot fn _generic_owner_qual(self, d: *Decl?) -> string {
        var rev  = llvm::SmallVector<*Decl, 2>()
        var *dc? = self._home_dc(unwrap!(d))
        while dc != &null && dc->is_type_scope() {
            if dc->dc_kind != DeclContextKind::Extension {
                rev.push_back(unwrap!(Speller::rep(dc->dc_owner)))
            }

            dc = dc->dc_parent
        }

        var s  = ""
        var ns = self.ns_segments(d)
        for var i: usize = 0; i < ns.size(); ++i {
            s += "::"
            s += ns[i]
        }

        var dependent = false
        var listed    = false
        for var i: usize = 0; i < rev.size(); ++i {
            var *o      = rev[rev.size() - 1 - i]
            var generic = DeclFacts::decl_generic_params(o).size() > 0
            s += "::"
            if dependent && generic {
                s += "template "
            }

            s += self.owner_segment(o)
            dependent = dependent || generic
            listed    = listed || generic || Speller::is_record_spec(o)
        }

        return if (listed) => (s) else => ""
    }

    /// A Kairo type pack parameter that lowers to `T&&... xs` (param_type):
    /// by value or `@move`, not `const` (`const T&&` binds no lvalue, so a
    /// const pack stays `const T... xs`), not `@inout` (its elements are the
    /// pointers the call passes). An imported C++ pack taken by value (`A...
    /// xs`) answers true as well, though each of its parameters is an object of
    /// its own; the type of `A&&... xs` or `const A&... xs` is a reference to
    /// the pack, which answers false.
    pub static fn forwarding_pack(p: *Declarations::ParamDecl?) -> bool {
        if p == &null || p->is_const || p->mode == ParamMode::Inout {
            return false
        }

        if !DeclFacts::param_is_type_pack(p) || p->type_ == &null || unwrap!(p->type_)->canonical == &null {
            return false
        }

        return isa_and_present<GenericParamType>(canon_unqual(unwrap!(p->type_)->canonical))
    }

    /// The C++ name of type pack `g`'s template parameter, without the
    /// `...` _gparam appends: `static_cast<T&&>(xs)...`.
    fn pack_param_name(self, g: *GenericParamType) -> string {
        var *owner? = Speller::rep(g->owner)
        var gps     = DeclFacts::decl_generic_params(owner)
        if (g->param_index as usize) >= gps.size() {
            self._ice(
                unwrap!(owner)->range,
                "CXXSpell: generic param index out of range",
            )
        }

        return self.tparam_name(gps[g->param_index as usize], owner)
    }

    /// The type pack `t` inside the open `for x in xs` over it is one
    /// element, `__remove_cvref(decltype(x))`. "" when no such loop is
    /// open. Not `T...`: the loop body is the lambda the fold calls per
    /// element, so a `T...` in it expands to every element at once (a
    /// record that takes one argument there is clang's "too many template
    /// arguments").
    fn pack_elem(self, t: *Type?) -> string {
        if t == &null {
            return ""
        }

        var *of = DeclFacts::argument_value_type(t)
        var k   = self.pe_gp.size()
        while k > 0 {
            k -= 1
            if self.pe_gp[k] == of {
                return "__remove_cvref(decltype(" + self.pe_name[k] + "))"
            }
        }

        return ""
    }

    /// The index of `d`'s type pack in its argument list, which is where
    /// a pack argument is the whole pack (`Seq<T...>`) and not one element
    /// of it (`Box<T>`); `d`'s parameter count when it has none. An
    /// extension member's list starts with its extension's arguments, which
    /// `written`, a call's own list, leaves out.
    static fn pack_start(d: *Decl?, written: bool = false) -> usize {
        var gps = Speller::template_params(d)
        var from = if (written) => (gps.size() - DeclFacts::decl_generic_params(d).size()) else => 0
        for var j = from; j < gps.size(); ++j {
            if gps[j]->is_pack {
                return j - from
            }
        }

        return gps.size() - from
    }

    /// A type argument written in a call, for args_str: its canonical type,
    /// or for a pack the node, since `T` and `T...` have one canonical.
    static fn written_arg(t: *Type) -> *Type {
        var *g? = dyn_cast_if_present<GenericParamType>(t->canonical)
        return if (g != &null && g->is_pack) => (t) else => unwrap!(t->canonical)
    }

    /// `sigil` goes between an unsubstituted pack's name and its `...`
    /// (`T&&...`, param_type).
    prot fn _gparam(self,
                    g:           *GenericParamType,
                    subst:       *InstanceEntry?,
                    const sigil: string = "") -> string {
        if g->owner == &null {
            kairo::std::ice_fail(
                "CXXSpell: canonical generic param with no owner",
            )
        }

        var *owner? = Speller::rep(g->owner)
        // A pack is only ever spelled expanded: a canonical pack parameter
        // stands for its expansion (`R<i32, E...>`'s argument, `...xs: T`'s
        // type), so it is `E...`, or under an instance its elements.
        if g->is_pack && self.pack_alias != &null {
            var ags = DeclFacts::decl_generic_params(owner)
            if (g->param_index as usize) < ags.size()
                && ags[g->param_index as usize] == self.pack_alias {
                return LowerTargets::adt_pack_elem()
            }
        }

        if g->is_pack {
            var els: [*Type]
            if self.subst_pack(g, subst, &els) {
                var ps = ""
                for var i: usize = 0; i < els.size(); ++i {
                    if i > 0 {
                        ps += ", "
                    }

                    ps += self.value_specifier(els[i], &null)
                }

                return ps
            }
        } else {
            // An instance's argument as the template has it: an array is
            // its record (type_specifier), which the parameter's `const &`
            // or `*` may follow; `void` is the unit class.
            var *t? = self.subst_for(g, subst)
            if t != &null {
                if Speller::is_unit(t) && !self.void_param_holds(owner, g->param_index as usize) {
                    return self.type_specifier(t, &null)
                }

                return self.value_specifier(t, &null)
            }
        }

        var gps = DeclFacts::decl_generic_params(owner)
        if (g->param_index as usize) >= gps.size() {
            self._ice(
                unwrap!(owner)->range,
                "CXXSpell: generic param index out of range",
            )
        }

        var nm = self.tparam_name(gps[g->param_index as usize], owner)
        if !g->is_pack
            && self.void_unit_owner != &null
            && Speller::rep(self.void_unit_owner) == owner {
            return "::" + LowerTargets::void_unit() + "<" + nm + ">"
        }

        return if (g->is_pack) => (nm + sigil + "...") else => nm
    }
}
