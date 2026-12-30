/// --- The Kairo Project ------------------ Codegen/Interface/Witness.k --- ///
///
/// Interface witnesses: the class template a generic body's call
/// through an interface bound goes through, its concept, and the
/// specializations for the conformances the template cannot reach.
///
///   \detail
///     Compiler/Spec/Witnesses.md is the contract. For `interface Scalable { fn
///     scale(const self, f: i32) -> i32 }` in module `ring`:
///
///       template <class __kairo_Self> struct Scalable_witness {        primary
///           static signed int scale(const __kairo_Self* self, signed int f)
///               requires requires { static_cast<auto (__kairo_Self::*)(signed
///                   int) const -> signed int>(&__kairo_Self::scale); }
///           { return self->scale(static_cast<decltype(f)&&>(f)); }
///       };
///       template <class __kairo_Self> concept Scalable_c = requires (...) {
///           ... };
///       template <> struct Scalable_witness<::ring::Metric> {           a row
///           static signed int scale(const ::ring::Metric* self, signed int f)
///           { return ::ring::__kairo_ext_Metric::scale(self,
///               static_cast<decltype(f)&&>(f)); }
///       };
///
///     The primary forwards to MEMBERS, constrained on an exact member
///     signature so a TU that lacks a specialization fails to compile rather
///     than compile a different witness (§7b.3). A row whose every
///     requirement is such a member needs nothing; any other row (an
///     extension member, a builtin conformer, an imported member) is a
///     specialization forwarding to the decls the row names (§7b.4).
///
///     Every witness member is declared as the requirement would be as an
///     extension member of Self, so the call site takes ExtensionLowering's
///     receiver rules unchanged: `[const ]Self*`, or `[const ]Self&` for an
///     operator, named as an extension operator is. Arguments are forwarded
///     as `static_cast<decltype(p)&&>(p)`, as operator forwarders do.
///
///     Built: named, operator and static requirements (a static member,
///     gated on a plain function pointer and called through Self), generic
///     requirements, named and operator (a member template, gated on the
///     callable form and left out of the concept, §7b.7), and every row
///     with a concrete conformer (a full specialization each, also for a row
///     a generic extension supplies structurally), a GENERIC declared
///     conformance (`extend <E> Wrap<E> impl I`: one partial
///     specialization, headed by the declaring decl, which the concrete
///     rows it covers use in place of their own), and requirements
///     inherited through a generic interface instance, concrete or
///     dependent (§7b.9), and constructor requirements: no member anywhere,
///     since `T(args)` is already the C++ for every conformer, only a
///     concept clause (§7b.3). Associated types
///         (Compiler/Spec/Interfaces.md#associated-types): every row
///     of an interface that declares one is a specialization, which opens
///     with `using Node = <the conformer's type>;`; the primary declares
///     none and leaves out every member whose signature names one, so a
///     type with no specialization fails the concept's `typename
///     I_witness<Self>::Node;` clause instead of hard-erroring inside the
///     primary's instantiation; a bounded body spells `T::Node` as
///     `typename I_witness<T>::Node` (Speller::assoc_spelling).
///
///   Import law: CodegenContext only.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "vector"
ffi "c++" import "llvm/Support/Allocator.h"

import AST::Context::InstantiationRegistry::{
    ConformanceRow,
    InstanceEntry,
}
import AST::DeclFacts::{
    decl_extension_of,
    decl_generic_params,
    decl_is_ctor_requirement,
    decl_is_imported,
    decl_is_instance,
    decl_is_requirement,
    decl_name,
    decl_pattern,
    fn_body_is_template,
    param_is_plain_value,
    plain_enum_of,
    tuple_decl_of,
}
import AST::LangItems::{
    LowerTargets,
    WellKnownType,
}
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    RecordType,
    builtin_for_cxx,
    builtin_info,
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
    ComposeState,
    FunctionDecl,
    InterfaceDecl,
    ParamDecl,
    StructDecl,
    TypeAliasDecl,
}
import AST::Node::Types::{
    FixedArrayType,
    PointerType,
}
import AST::OperatorFacts::OperatorFacts
import Codegen::CodegenContext::CodegenContext
import Codegen::CodegenICE::codegen_ice
import Codegen::Emit::EmitIR::EmitIR
import Codegen::Spell::Spell::Speller
import Codegen::WrapForms::WrapForms
import Location::SourceRange::SourceRange
import Support::Ascii::find_word
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// One witness plan entry: an interface's primary and concept (`row`
/// null), or one conformance row's specialization. EmitPlan's, like
/// ExtScope: tier 0 declares a primary, tier 1 defines either kind.
pub class WitnessPiece {
    pub var iface: *Decl?           = null ///< the InterfaceDecl's representative.
    pub var row:   *ConformanceRow? = null ///< null for the primary.
    /// Tier-1 decls the definition needs complete: by-value records in a
    /// member signature, and a specialization's conformer.
    pub var deps: [*Decl]
    /// A specialization's extension scopes (EmitPlan's `_scopes` indexes):
    /// it calls their static members, so it follows their definitions.
    pub var scopes: [usize]
    /// Interfaces whose primary (and concept) must come first: a
    /// specialization's own interface, a concept's bases.
    pub var after: [*Decl]
    /// The identity across plans and includes: the witness and its Self.
    pub var key: string
    /// A `std::hash<K>` ADAPTER for `row` (K impl Hash), not a witness: an
    /// imported C++ container keyed by a Kairo record (`cxx::std::
    /// unordered_map<string, V>`) defaults its hasher to `std::hash<K>`,
    /// whose primary is disabled for any type C++ was not told about. Tier
    /// 0 declares the specialization in namespace std, its call operator
    /// only declared, so it precedes every record whose field instantiates
    /// the hasher (K need only be declared); tier 1 defines the operator,
    /// forwarding to `Hash_witness<K>::hash`, after the row's
    /// specialization when it has one. Equality needs nothing: libc++'s
    /// `std::equal_to<K>` is `a == b`, and Hash's `op ==` is a member.
    pub var std_hash: bool = false
    fn WitnessPiece(self) { }
}

pub class EmitWitness {
    priv var _cg:    *CodegenContext
    priv var _spell: *Speller
    /// Substitutions for requirements inherited through a DEPENDENT generic
    /// instance (members_with): no registry entry exists for one, so they
    /// are minted here and live as long as this emitter, which outlives
    /// every member list it hands out. `_dep_src` is parallel: the source
    /// type each was made for, so one leaf's requirements share an entry.
    priv var _dep_arena: llvm::SpecificBumpPtrAllocator<InstanceEntry>
    priv var _dep_src:   [*Type]
    priv var _dep_ent:   [*InstanceEntry]

    fn EmitWitness(self, cg: *CodegenContext, spell: *Speller) {
        self._cg    = cg
        self._spell = spell
    }

    priv fn _ice(self, at: SourceRange, const msg: string) {
        codegen_ice(self._cg->ctx, at, msg)
    }

    /// # the members

    /// `idecl`'s requirements as witness members, PARALLEL to its composed
    /// requirement list (and so to a row's witnesses): null for an
    /// associated type, which has no member yet. An interface never composed
    /// (poisoned upstream) gives its own methods.
    fn members(self, idecl: *InterfaceDecl) -> [*FunctionDecl?] {
        var substs: [*InstanceEntry?]
        return self.members_with(idecl, &substs)
    }

    /// members(), and per member the instance entry its types are spelled
    /// through: a requirement inherited through a CONCRETE generic instance
    /// (`derives Container<i32>`) is spelled at that instance's arguments,
    /// as a specialization's are. Null for an own member or a non-generic
    /// source, so the caller's own substitution applies.
    ///
    /// One inherited through a DEPENDENT instance (`interface <T> F derives
    /// Container<T>`) is two substitutions deep: Container's E is F's T, and
    /// F's T is the row's argument. Without `row` (the primary, the
    /// concept) only the first applies, and it is enough: the text is
    /// written inside F's template, where F's T is in scope. With `row` (a
    /// specialization) the source as Sema substituted it at the row's
    /// arguments (ConformanceRow::sources, `Container<i32>`) is a concrete
    /// instance, and its entry is both at once, or, for a generic row, an
    /// instance over the declaring decl's parameters (`Container<E>`),
    /// spelled through _dep_subst inside the partial specialization.
    fn members_with(self,
                    idecl:         *InterfaceDecl,
                    @inout substs: [*InstanceEntry?],
                    row:           *ConformanceRow? = null) -> [*FunctionDecl?] {
        var out: [*FunctionDecl?]
        if idecl->compose_state != (ComposeState::Done as u8) {
            for var i: usize = 0; i < idecl->methods.size(); ++i {
                out.push(idecl->methods[i])
                substs.push(&null)
            }

            return out
        }

        var *me? = Speller::rep(idecl)
        for var i: usize = 0; i < idecl->requirements.size(); ++i {
            var *r                   = idecl->requirements.get(i)
            var *f?                  = dyn_cast<FunctionDecl>(r->decl)
            var sub: *InstanceEntry? = null
            if f != &null
                && !is_null_addr(r->source)
                && isa_and_present<RecordType>(canon_unqual(r->source)) {
                var *src = cast<RecordType>(unwrap!(canon_unqual(r->source)))
                var *sd? = Speller::rep(decl_pattern(Speller::rep(src->decl)))

                if sd != me && decl_generic_params(sd).size() > 0 {
                    if !src->is_dependent() {
                        sub = self._iface_subst(src)
                    } else if row == &null {
                        sub = self._dep_subst(sd, src)
                    } else {
                        var *at_row? = if (i < row->sources.size()) => (row->sources[i] as *Type?)
                                       else => &null
                        sub = self._subst_of(at_row)
                        // A row's sources are at its own arguments: instances,
                        // or for a generic row instances over its declaring
                        // decl's parameters; a null here would spell the
                        // leaf's own parameters, which are not in scope.
                        if sub == &null {
                            self._ice(
                                Speller::at(r->decl),
                                "EmitWitness: a row with no source for an inherited requirement; ConformanceChecking records it at the row's arguments",
                            )
                        }
                    }
                }
            }

            out.push(f)
            substs.push(sub)
        }

        return out
    }

    /// # the decision (§7b.4)

    /// False when the primary serves `row`: every requirement is met by a
    /// member function of a Kairo record conformer whose C++ signature is
    /// the witness member's forwarded-to signature exactly. Decided from
    /// spellings, never by lookup; an imported member is always
    /// specialized, since its C++ type is not Kairo's to compare.
    fn needs_specialization(self, row: *ConformanceRow?) -> bool {
        if row == &null || row->conformer == &null || row->refused {
            return true
        }

        // The associated types are the specialization's member types, and
        // the primary declares none (see the file header).
        if self.has_assoc(cast<InterfaceDecl>(unwrap!(unwrap!(row)->iface_decl))) {
            return true
        }

        // Nothing to forward: every requirement is a constructor (or an
        // associated type), and the primary is already right, for a
        // builtin conformer too: an empty specialization would be noise.
        if !self._has_members(cast<InterfaceDecl>(unwrap!(unwrap!(row)->iface_decl))) {
            return false
        }

        if !isa_and_present<RecordType>(row->conformer) { // a builtin has no members.
            return true
        }

        var *x? = cast<RecordType>(unwrap!(row->conformer))->decl
        if decl_is_imported(Speller::rep(x)) {
            return true
        }

        var *idecl                    = cast<InterfaceDecl>(unwrap!(unwrap!(row)->iface_decl))
        var *subst?                   = self._subst_of(row->iface)
        var subs:   [*InstanceEntry?]
        var ms                        = self.members_with(idecl, &subs, row)
        for var i: usize = 0; i < ms.size(); ++i {
            var *m? = ms[i]
            if m == &null { // an associated type: no member yet.
                continue
            }

            // A constructor slot has no member to forward to, and its witness
            // may be the record itself (its implicit default constructor).
            if decl_is_ctor_requirement(m) {
                continue
            }

            var *w? = dyn_cast_if_present<FunctionDecl>(
                if (i < row->witnesses.size()) => (row->witnesses[i]) else => null,
            )

            if w == &null {
                return true
            }

            if decl_extension_of(w) != &null {
                return true
            }

            if decl_is_imported(w) {
                return true
            }

            // The primary's member is an ordinary function, which cannot
            // call an eval one (_forwarder_eval).
            if w->is_eval() {
                return true
            }

            if w->is_operator != m->is_operator {
                return true
            }

            // A derived witness (`op <=>` meeting `op ==`): the call is
            // compared, which no forwarding primary member does.
            if w->is_operator && OperatorFacts::op_kind(w) != OperatorFacts::op_kind(m) {
                return true
            }

            // The requirement as its own witness: the primary's member
            // forwards to a member the conformer does not have.
            if decl_is_requirement(w) {
                return true
            }

            var *ms_sub? = if (subs[i] != &null) => (subs[i]) else => subst
            if self._member_sig(w, &null, "") != self._member_sig(
                m,
                ms_sub,
                self._spell->_type(row->conformer),
            ) {
                return true
            }
        }

        return false
    }

    /// `idecl` (composed) requires an associated type, generic or not.
    fn has_assoc(self, idecl: *InterfaceDecl?) -> bool {
        if idecl == &null || idecl->compose_state != (ComposeState::Done as u8) {
            return false
        }

        for var i: usize = 0; i < idecl->requirements.size(); ++i {
            if isa<TypeAliasDecl>(idecl->requirements.get(i)->decl) {
                return true
            }
        }

        return false
    }

    /// `m`'s signature names an associated type: the primary has no
    /// member type to spell it with.
    priv fn _names_assoc(self, m: *FunctionDecl) -> bool {
        if Speller::mentions_assoc(m->return_type) {
            return true
        }

        for var i: usize = 0; i < m->params.size(); ++i {
            var *p = m->params[i]
            if !is_null_addr(p) && !p->is_self && Speller::mentions_assoc(p->type_) {
                return true
            }
        }

        return false
    }

    /// Some requirement of `idecl` is a witness member: neither an
    /// associated type nor a constructor.
    priv fn _has_members(self, idecl: *InterfaceDecl) -> bool {
        var ms = self.members(idecl)
        for var i: usize = 0; i < ms.size(); ++i {
            if ms[i] != &null && !decl_is_ctor_requirement(ms[i]) {
                return true
            }
        }

        return false
    }

    /// `R (P1, P2) const` of a member, as the member pointer cast spells it,
    /// with `m`'s bare Self spelled `self_s` (empty: `m` has none).
    priv fn _member_sig(self,
                        m:            *FunctionDecl,
                        subst:        *InstanceEntry?,
                        const self_s: string) -> string {
        return self._member_ret(m, subst, self_s) + " " + self._member_params(
            m,
            subst,
            self_s,
        )
    }

    /// `m`'s return type as _member_sig spells it, Self read as `self_s`;
    /// with `value`, what a panicking `m` returns when it does not panic.
    priv fn _member_ret(self,
                        m:            *FunctionDecl?,
                        subst:        *InstanceEntry?,
                        const self_s: string,
                        value:        bool = false) -> string {
        var *saved_i? = self._spell->self_iface
        var saved_s   = self._spell->self_spelling.copy()
        if self_s.size() > 0 {
            self._self_as(unwrap!(m), self_s)
        }

        var r = if (value && unwrap!(m)->return_type != &null) => (self._spell->_type(
                    unwrap!(m)->return_type,
                    subst,
                ))
                else => self._ret(unwrap!(m), subst)
        self._spell->self_iface    = saved_i
        self._spell->self_spelling = saved_s.copy()
        return r
    }

    /// `(params) [const]`, the rest of _member_sig after the return type.
    priv fn _member_params(self,
                           m:            *FunctionDecl,
                           subst:        *InstanceEntry?,
                           const self_s: string) -> string {
        var *saved_i? = self._spell->self_iface
        var saved_s   = self._spell->self_spelling.copy()
        if self_s.size() > 0 {
            self._self_as(m, self_s)
        }

        var s        = "("
        var k: usize = 0
        for var i: usize = 0; i < m->params.size(); ++i {
            var *p = m->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            if k > 0 {
                s += ", "
            }

            s += self._spell->param_decl(p, "", subst, &null, m)
            k += 1
        }

        if Speller::op_is_postfix(m) {
            s += if (k > 0) => (", int") else => "int"
        }

        s += ")"
        if m->is_const() {
            s += " const"
        }

        self._spell->self_iface    = saved_i
        self._spell->self_spelling = saved_s.copy()
        return s
    }

    /// # text

    /// Tier 0: `template <class __kairo_Self, ...> struct I_witness;`.
    fn fwd(self, p: *WitnessPiece) {
        if p->std_hash {
            self._std_hash_decl(p)
            return
        }

        self._cg->out()->spell(
            self._at(p),
            self._head(p->iface) + " struct " + self._leaf_witness(p->iface) + ";",
        )
    }

    /// Tier 1: the primary, or a row's specialization. `ahead`: a
    /// requirement's result type may be declared only here
    /// (InterfaceEmitter::cycle_defs off in a cycle). C++ refuses a body
    /// there unless its result depends on a template parameter, so in a
    /// template the result does.
    fn def(self, p: *WitnessPiece, ahead: bool = false) {
        if p->std_hash {
            self._std_hash_def(p)
            return
        }

        if p->row == &null {
            self._primary(p, ahead)
            return
        }

        self._specialization(p, ahead)
    }

    /// Tier 0, inside `namespace std`: the adapter's class (WitnessPiece::
    /// std_hash). Its operator is defined out of line (_std_hash_def), so
    /// the class needs K declared only.
    priv fn _std_hash_decl(self, p: *WitnessPiece) {
        var x = self._spell->type_specifier(unwrap!(p->row)->conformer)
        self._cg->out()->spell(
            self._at(p),
            "template <> struct " + LowerTargets::cxx_std_hash_leaf() + "<" + x + "> { " + LowerTargets::cxx_size_t() + " operator()(const " + x + " & v) const noexcept; };",
        )
    }

    /// Tier 1, inside `namespace std`: the adapter's operator, the Kairo
    /// hash through the witness, the same call a `{K: V}` makes.
    priv fn _std_hash_def(self, p: *WitnessPiece) {
        var x = self._spell->type_specifier(unwrap!(p->row)->conformer)
        var w = self._spell->witness_name(p->iface) + self._spell->witness_args(
            x,
            unwrap!(p->row)->iface,
        )

        // The two-word library's `hash` feeds a Hasher the caller owns: the
        // adapter makes one (seed 0, as a C++ container has none to give),
        // runs the witness over it and returns what it finishes with.
        var *hm? = self._hash_requirement(p->iface)
        var *hp? = if (hm != &null) => (self._hasher_param(hm)) else => &null
        var body = "return " + w + "::hash(" + LowerTargets::address_of("v") + ");"
        if hp != &null {
            body = self._spell->_type(
                hp->type_,
            ) + " h(0); " + w + "::hash(" + LowerTargets::address_of(
                "v",
            ) + ", h); return static_cast<" + LowerTargets::cxx_size_t() + ">(h." + LowerTargets::hasher_finish() + "());"
        }

        self._cg->out()->spell(
            self._at(p),
            "inline " + LowerTargets::cxx_size_t() + " " + LowerTargets::cxx_std_hash_leaf() + "<" + x + ">::operator()(const " + x + " & v) const noexcept { " + body + " }",
        )

        self._cg->out()->brk()
    }

    /// Tier 0: the concept. Ahead of every head that names it (a bounded
    /// record's forward declaration included) and of the primary's
    /// definition: it names only the declared witness, and its
    /// requires-parameters need their types declared, not complete.
    fn concept_def(self, p: *WitnessPiece?) {
        self._concept(unwrap!(p))
    }

    priv fn _primary(self, p: *WitnessPiece, ahead: bool) {
        var *idecl = cast<InterfaceDecl>(unwrap!(p->iface))
        var at     = self._at(p)
        var me     = LowerTargets::witness_self()
        self._cg->out()->spell(
            at,
            self._head(p->iface) + " struct " + self._leaf_witness(p->iface) + " {",
        )

        var subs: [*InstanceEntry?]
        var ms                      = self.members_with(idecl, &subs)
        for var i: usize = 0; i < ms.size(); ++i {
            var *m? = ms[i]
            if m == &null || m->is_poisoned() || decl_is_ctor_requirement(m) {
                continue
            }

            if self._names_assoc(m) { // the specializations' alone.
                continue
            }

            // A member of a template: one over a Self whose own member is not
            // constexpr is still valid C++
            var ev    = if (m->is_eval_maybe()) => ("constexpr ") else => ""
            var decl  = self._member_decl(m, subs[i], me, ev, false, ahead, me)
            var leaf  = self._spell->leaf(m)
            var own   = self._own_args(m)
            var targs = if (own.size() > 0) => ("<" + own + ">") else => ""
            var gate  = ""
            if targs.size() > 0 {
                // A GENERIC requirement has no member pointer to cast without
                // its arguments: the gate is the callable form, the one corner
                // that keeps 7b.3's hazard (§7b.12, question 6).
                gate = "requires requires { " + self._member_call(
                    m,
                    me,
                    LowerTargets::witness_receiver_name(),
                    "template " + leaf + targs,
                ) + "; }"
            } else {
                // A static requirement is gated on a plain function pointer: a
                // static member's address is not a pointer to member.
                var owner = if (m->is_method()) => (me.copy()) else => ""
                gate = "requires requires { static_cast<" + self._pointer_to_member(
                    m,
                    subs[i],
                    me,
                    owner,
                ) + ">(&" + me + "::" + leaf + "); }"
            }

            var call = self._member_call(m, me, LowerTargets::witness_receiver_name(), (if (targs.size() > 0) => ("template " + leaf + targs) else => leaf))
            self._cg->out()->spell(
                Speller::at(m),
                decl.copy() + " " + gate + " { return " + call + "; }",
            )

            // A builtin's own operator, for a Self no Kairo row names (a C++
            // instantiation's `int`): the second member is constrained on
            // the operator being built in, which no type with the member
            // operator the first one forwards to is.
            var ng = self._native_gate(m, me)
            if ng.size() > 0 {
                self._native_member(m, decl + " requires " + ng, subs[i], me)
            }
        }

        self._cg->out()->spell(at, "};")
        // A const type conforms as its unqualified type does: `const i32`
        // is what `extend <T impl I> View<T>` binds T to on a
        // `View<const i32>`, and no conformance row names a const type. Its
        // witness is the unqualified type's, whose members take a `const
        // S *` receiver where the requirement is `const self`; a `self`
        // requirement takes `S *`, which a const object does not give.
        self._cg->out()->spell(
            at,
            self._head(p->iface) + " struct " + self._leaf_witness(p->iface) + self._self_params(
                p->iface,
                "const ",
            ) + " : " + self._leaf_witness(p->iface) + self._self_params(
                p->iface,
            ) + " {};",
        )

        // A reference conforms to nothing. C++ asks for one where it tries a
        // `T &&` parameter with an lvalue, and the primary's `S *` receiver
        // would be a hard error inside that check, not a plain false.
        self._cg->out()->spell(
            at,
            self._head(p->iface) + " struct " + self._leaf_witness(p->iface) + self._self_params(
                p->iface,
                "",
                " &",
            ) + " {};",
        )

        // An array conforms only through a row's full specialization (its
        // view's members, ConformanceRow::view): the primary's members
        // return or take Self by value, and C++ rejects a function returning
        // an array while it instantiates the class, a hard error inside a
        // concept check (`Copyable_c<int[2]>` on a `Slice<int[2]>` member)
        // where an absent member is a plain false. The const array form is
        // its own partial, or `const S[N]` would match both `const S` and
        // `S[N]` and neither is more specialized.
        var n = LowerTargets::witness_extent()
        var ahd = self._head(
            p->iface,
            ", " + LowerTargets::cxx_size_t() + " " + n,
        )

        var arr  = self._self_params(p->iface, "", "[" + n + "]")
        var carr = self._self_params(p->iface, "const ", "[" + n + "]")
        self._cg->out()->spell(
            at,
            ahd.copy() + " struct " + self._leaf_witness(p->iface) + arr + " {};",
        )

        self._cg->out()->spell(
            at,
            ahd + " struct " + self._leaf_witness(p->iface) + carr + " : " + self._leaf_witness(
                p->iface,
            ) + arr + " {};",
        )

        self._cg->out()->brk()
    }

    /// `I_c<S, A...> = (bases' concepts) && requires (...) { each member; }`.
    /// True for every instance Kairo enumerated (ConformanceChecking proved
    /// its row); its job is the instantiations Kairo cannot see (§7b.7).
    priv fn _concept(self, p: *WitnessPiece) {
        var *idecl    = cast<InterfaceDecl>(unwrap!(p->iface))
        var me        = LowerTargets::witness_self()
        var self_args = self._self_params(p->iface)
        var s = self._head(p->iface) + " concept " + self._leaf_concept(
            p->iface,
        ) + " = "
        // No base concepts: the requirement list already holds everything
        // the interface derives (InterfaceComposition, D4).
        var conj                      = ""
        var parms                     = ""
        var body                      = ""
        var k:      usize             = 0
        var subs:   [*InstanceEntry?]
        var ms                        = self.members_with(idecl, &subs)
        var saved_q                   = self._spell->assoc_self_qual.copy()
        self._spell->assoc_self_qual = self._spell->witness_name(p->iface) + self_args
        for var i: usize = 0; i < ms.size(); ++i {
            var *m? = ms[i]
            if m == &null || m->is_poisoned() {
                continue
            }

            // A generic requirement has no argument to call it with (§7b.7).
            if m->generic_params.size() > 0 {
                continue
            }

            // A constructor requirement is the one clause that names no
            // witness member: `__kairo_Self(a0)`, the construction a bounded
            // body's `T(args)` performs, so a host's class without it fails
            // at the call.
            var ctor = decl_is_ctor_requirement(m)
            // A static requirement is called with no receiver.
            var args = ""
            var fwd  = ""
            if m->is_method() && !ctor {
                var r = LowerTargets::witness_recv(i)
                if parms.size() > 0 {
                    parms += ", "
                }

                parms += self._receiver(m, me) + " " + r
                args = r.copy()
            }

            var *saved_i? = self._spell->self_iface
            var saved_s   = self._spell->self_spelling.copy()
            self._self_as(m, me)
            for var j: usize = 0; j < m->params.size(); ++j {
                var *q = m->params[j]
                if is_null_addr(q) || q->is_self {
                    continue
                }

                var a = LowerTargets::witness_arg(k)
                k += 1
                if parms.size() > 0 {
                    parms += ", "
                }

                parms += self._spell->param_decl(q, a, subs[i], &null, m)
                if args.size() > 0 {
                    args += ", "
                }

                // A by-value parameter is forwarded as the witness forwards
                // it: the clause then asks for the move its call makes, where
                // the bare name is an lvalue no `T&&` binds and a MOVE type
                // cannot copy. A builtin copies either way.
                if param_is_plain_value(q)
                    && !isa_and_present<BuiltinType>(canon_unqual(unwrap!(q->type_)->canonical)) {
                    args += "static_cast<decltype(" + a + ")&&>(" + a + ")"
                } else {
                    args += a
                }

                // Forwarded as the witness forwards: a by-value `other: Self`
                // is then an rvalue, so a `@move` requirement's clause asks
                // for a move constructor, not a copy one.
                if fwd.size() > 0 {
                    fwd += ", "
                }

                fwd += "static_cast<decltype(" + a + ")&&>(" + a + ")"
            }

            self._spell->self_iface    = saved_i
            self._spell->self_spelling = saved_s.copy()
            if ctor {
                body += " " + me + "(" + fwd + ");"
                continue
            }

            if Speller::op_is_postfix(m) {
                args += (if (args.size() > 0) => (", ") else => "") + "0"
            }

            body += " " + self._spell->witness_name(
                p->iface,
            ) + self_args + "::" + self._spell->witness_member_name(m) + "(" + args + ");"
        }

        self._spell->assoc_self_qual = saved_q.copy()
        // Each associated type first: a type with no specialization has none,
        // and fails here rather than at a member that names it.
        var tn    = ""
        var probe = ""
        if idecl->compose_state == (ComposeState::Done as u8) {
            for var i: usize = 0; i < idecl->requirements.size(); ++i {
                var *ta? = dyn_cast<TypeAliasDecl>(
                    idecl->requirements.get(i)->decl,
                )

                if ta == &null {
                    continue
                }

                // A generic associated type has no argument to name it at,
                // so the member template itself is probed, as a template
                // template argument: a type with no specialization has none.
                // Without it the concept of an interface that requires only
                // such types holds of every type, and a partial
                // specialization the interface selects would take arguments
                // Kairo gave to another body. One with a value parameter
                // matches no `template <class...> class` and stays unprobed.
                if ta->generic_params.size() > 0 {
                    var types_only = true
                    for var g: usize = 0; g < ta->generic_params.size(); ++g {
                        var *gp = ta->generic_params[g]
                        if is_null_addr(gp) || gp->is_const_param {
                            types_only = false
                        }
                    }

                    if !types_only {
                        continue
                    }

                    probe = self._leaf_witness(p->iface) + LowerTargets::witness_probe_suffix()
                    tn += " typename " + self._spell->witness_name(
                        p->iface,
                    ) + LowerTargets::witness_probe_suffix() + "<" + self._spell->witness_name(
                        p->iface,
                    ) + self_args + "::template " + self._spell->leaf(ta) + ">;"

                    continue
                }

                tn += " typename " + self._spell->witness_name(
                    p->iface,
                ) + self_args + "::" + self._spell->leaf(ta) + ";"
            }
        }

        if tn.size() > 0 {
            if conj.size() > 0 {
                conj += " && "
            }

            conj += "requires {" + tn + " }"
        }

        if body.size() > 0 {
            if conj.size() > 0 {
                conj += " && "
            }

            conj += if (parms.size() == 0) => ("requires {") else => "requires (" + parms + ") {"
            conj += body + " }"
        }

        if conj.size() == 0 {
            conj = "true"
        }

        // The probe's template, declared with the concept that names it
        // (a declaration may repeat; the concept is guarded in a header).
        if probe.size() > 0 {
            self._cg->out()->spell(
                self._at(p),
                "template <template <class...> class> struct " + probe + ";",
            )
        }

        self._cg->out()->spell(self._at(p), s + conj + ";")
        self._cg->out()->brk()
    }

    priv fn _specialization(self, p: *WitnessPiece, ahead: bool) {
        var *row?   = p->row
        var *idecl  = cast<InterfaceDecl>(unwrap!(unwrap!(row)->iface_decl))
        var at      = self._at(p)
        var *subst? = self._subst_of(unwrap!(row)->iface)
        var x       = self._spell->type_specifier(unwrap!(row)->conformer)
        self._cg->out()->spell(
            at,
            self._spec_head(unwrap!(row)) + "struct " + self._leaf_witness(
                p->iface,
            ) + self._spell->witness_args(x, unwrap!(row)->iface) + " {",
        )

        if unwrap!(row)->refused {
            self._cg->out()->spell(
                at,
                "using " + LowerTargets::witness_refused() + " = void; };",
            )

            self._cg->out()->brk()
            return
        }

        // A pointer conformer is named through an alias inside: the members
        // spell Self as text, and `const ` in front of `int *` would make
        // `const int *` (a pointer to const) where `const Self` is meant.
        // An array conformer likewise: `const int[2] *` is no type, and
        // `const __kairo_Self *` is the pointer to the array.
        var is_ptr = isa_and_present<PointerType>(canon_unqual(unwrap!(row)->conformer))
        // A Kairo plain enum is hashed by its value (the Hash lang item's `hash`
        // in ConformanceChecking::_is_std_hash_slot); a C++ enum keeps std::hash.
        var *pen?  = plain_enum_of(unwrap!(row)->conformer)
        var by_val = pen != &null && !decl_is_imported(pen)
        if is_ptr || isa_and_present<FixedArrayType>(canon_unqual(unwrap!(row)->conformer)) {
            self._cg->out()->spell(
                at,
                "using " + LowerTargets::witness_self() + " = " + x + ";",
            )

            x = LowerTargets::witness_self()
        }

        // The associated types, ahead of the members whose signatures name
        // them: the conformer's alias, or the default it took.
        if idecl->compose_state == (ComposeState::Done as u8) {
            for var i: usize = 0; i < idecl->requirements.size(); ++i {
                var *ta? = dyn_cast<TypeAliasDecl>(
                    idecl->requirements.get(i)->decl,
                )

                if ta == &null {
                    continue
                }

                var *at_t? = if (i < unwrap!(row)->assoc_types.size()) => (unwrap!(row)->assoc_types[i]) else => &null
                if at_t == &null {
                    self._ice(
                        Speller::at(ta),
                        "EmitWitness: a row with no type for an associated type; ConformanceChecking records only complete rows on an instance",
                    )
                }

                self._cg->out()->spell(
                    Speller::at(ta),
                    self._assoc_head(ta, row, i) + "using " + self._spell->leaf(
                        ta,
                    ) + " = " + self._spell->_type(at_t, subst) + ";",
                )
            }
        }

        var subs: [*InstanceEntry?]
        var ms                      = self.members_with(idecl, &subs, row)
        for var i: usize = 0; i < ms.size(); ++i {
            var *m? = ms[i]
            if m == &null || m->is_poisoned() || decl_is_ctor_requirement(m) {
                continue
            }

            var *w? = dyn_cast_if_present<FunctionDecl>(
                if (i < unwrap!(row)->witnesses.size()) => (unwrap!(row)->witnesses[i]) else => null,
            )

            if w == &null {
                self._ice(
                    Speller::at(m),
                    "EmitWitness: a row with no decl for a requirement; ConformanceChecking records only complete rows on an instance",
                )
            }

            var *msub? = if (subs[i] != &null) => (subs[i]) else => subst
            // A conformer met structurally keeps its own result: a
            // smaller set's panic result, or a plain value when it does not
            // panic. A declared one returns the requirement's
            // (panic_requirement_of), but one method may meet many
            // interfaces, so the witness converts instead, as a widened `fn`
            // value does: `__kairo_pcall<R>` forwards a panic result whole
            // and makes a plain value (or nothing) Ok. A generator's handle
            // of a smaller set is widened by the requirement's handle's
            // converting constructor (PanicYield)
            var widens = !decl_is_requirement(w)
                && (m->panic_result != &null || m->panic_gen != &null)
                && self._member_ret(w, &null, "") != self._member_ret(
                    m,
                    msub,
                    x,
                )

            var ev = self._forwarder_eval(
                unwrap!(row),
                unwrap!(m),
                unwrap!(w),
                widens,
            )

            var decl = self._member_decl(
                m,
                msub,
                x,
                ev,
                ev == "consteval " && self._waits_for_body(
                    unwrap!(row),
                    unwrap!(m),
                    unwrap!(w),
                ),
                ahead,
                if (EmitWitness::is_generic_row(unwrap!(row))) => (x.copy()) else => "",
            )

            // A member with no conformer's member to call, built as Kairo
            // on the row (WitnessBodyLowering): a tuple's or an enum with
            // payloads' `==` / `hash`, written as every lowered body is.
            var *held? = unwrap!(row)->body_of(i)
            if held != &null {
                self._cg->out()->spell(Speller::at(m), decl)
                EmitIR(self._cg).witness_body(unwrap!(held))
                continue
            }

            if unwrap!(row)->bodied() && !unwrap!(row)->bodies_done {
                self._ice(
                    Speller::at(m),
                    "EmitWitness: a tuple's or an enum's row with no bodies built; WitnessBodyLowering builds them in a TU that sees the row, after the enum is laid out, by the end of Sema",
                )
            }

            // The requirement as its own witness: the conformer's builtin
            // operator (ConformanceChecking::_native_implementation).
            if decl_is_requirement(w) && m->is_operator {
                self._native_member(m, decl, msub, x)

                continue
            }

            var ea: [*Type]
            unwrap!(row)->ext_args_of(i, &ea)
            // An array conformer met by its slice view's member: that member
            // is called on the view built over the array (ConformanceRow::view).
            var *fa? = if (self._through_view(unwrap!(row), unwrap!(w))) => (dyn_cast_if_present<FixedArrayType>(
                           canon_unqual(unwrap!(row)->conformer),
                       ))
                       else => &null
            var call = self._target(
                w,
                m,
                x,
                unsafe &ea,
                unwrap!(row->conformer)->is_dependent(),
                is_ptr,
                if (fa != &null) => (self._spell->_type(unwrap!(row)->view)) else => "",
                fa,
                by_val,
            )

            // A comparison met through the operator a use derives it from
            // (ConformanceChecking::_derived_implementation) compares the
            // call as the use does.
            if m->is_operator && w->is_operator {
                call = WrapForms::derived_cmp(
                    OperatorFacts::op_kind(w),
                    OperatorFacts::op_kind(m),
                    call,
                )
            }

            if widens {
                var want = self._member_ret(m, msub, x)
                call = if (m->panic_result != &null) => (self._panic_as(want) + call + "; })")
                       else => want + "(" + call + ")"
            }

            self._cg->out()->spell(
                Speller::at(m),
                decl + " { return " + call + "; }",
            )
        }

        self._cg->out()->spell(at, "};")
        self._cg->out()->brk()
    }

    /// `template <class K> ` for generic associated type `ta` in `row`:
    /// the member alias template's parameters are those of the decl that
    /// supplies it (the conformer's `type <K> Map = ...`, or the requirement
    /// for a default), since the row's type is spelled over them. "" for a
    /// plain associated type.
    priv fn _assoc_head(self, ta: *TypeAliasDecl, row: *ConformanceRow, i: usize) -> string {
        if ta->generic_params.size() == 0 {
            return ""
        }

        var w: *Decl? = if (i < row->witnesses.size()) => (row->witnesses[i]) else => null
        if w == &null {
            w = ta
        }

        var gps = decl_generic_params(Speller::rep(w))
        if gps.size() != ta->generic_params.size() {
            self._ice(
                Speller::at(ta),
                "EmitWitness: a generic associated type supplied by a decl of another arity; ConformanceChecking matches arities",
            )
        }

        var s = "template <"
        for var k: usize = 0; k < gps.size(); ++k {
            if k > 0 {
                s += ", "
            }

            s += "class "
            s += self._spell->tok_name(
                gps[k]->name,
                Speller::fid_of(Speller::rep(w)),
            )
        }

        return s + "> "
    }

    /// The call a specialization member makes: the extension member,
    /// qualified, receiver first (none for a static); or the conformer's own
    /// member, through `x` for a static.
    priv fn _target(self,
                    w:          *FunctionDecl?,
                    m:          *FunctionDecl,
                    const x:    string,
                    ext_args:   unsafe *[*Type],
                    dep:        bool,
                    ptr:        bool                = false,
                    const view: string              = "",
                    fa:         *FixedArrayType?    = null,
                    by_val:     bool                = false) -> string {
        var args = self._forward(m, view, fa)
        if decl_is_requirement(w) {
            // The Hash lang item's `hash` (ConformanceChecking::_is_std_hash_slot,
            // the only named requirement Sema lets stand as its own
            // witness): a pointer's is its address (HashMap mixes every
            // hash before it indexes, so an identity hash is enough), and an
            // imported C++ type's is `std::hash<X>`.
            // The Copyable lang item's `copy` on a COPY type with no `copy`
            // of its own (ConformanceChecking::_is_copyable_slot): the
            // result is built from the receiver by its copy constructor,
            // once, in the caller's storage.
            if self._is_lang_slot(m, WellKnownType::Copyable) {
                return "*" + LowerTargets::witness_receiver_name()
            }

            if !self._is_lang_slot(m, WellKnownType::Hash) {
                self._ice(
                    Speller::at(m),
                    "EmitWitness: requirement `" + decl_name(
                        (unwrap!(m->semantic_dc))->owner_decl(),
                    ) + "::" + decl_name(
                        m,
                    ) + "` stands as its own witness and is neither the Hash lang item's `hash` nor the Copyable lang item's `copy`; ConformanceChecking admits no other named requirement",
                )
            }

            var hv = "static_cast<" + LowerTargets::cxx_size_t() + ">(" + LowerTargets::cxx_std_hash() + "<" + x + ">{}(*" + LowerTargets::witness_receiver_name() + "))"
            if ptr {
                hv = "reinterpret_cast<" + LowerTargets::cxx_size_t() + ">(*" + LowerTargets::witness_receiver_name() + ")"
            } else if by_val {
                hv = "static_cast<" + LowerTargets::cxx_size_t() + ">(*" + LowerTargets::witness_receiver_name() + ")"
            }

            // The two-word library's `hash(const self, @inout h: Hasher)`
            // returns nothing: the same value goes into the hasher.
            var *hp? = self._hasher_param(m)
            if hp != &null {
                return self._pname(
                    m,
                    hp,
                ) + "." + LowerTargets::hasher_write_usize() + "(" + hv + ")"
            }

            return hv
        }

        // A generic requirement's arguments are the witness member's own
        // parameters, spelled: nothing is left for deduction to choose.
        var own     = self._own_args(m)
        var targs   = if (own.size() > 0) => ("<" + own + ">") else => ""
        var *x_ext? = decl_extension_of(w)
        if x_ext != &null {
            // A generic extension's member takes the extension's arguments
            // first, as the row bound them (Speller::template_params order).
            var ne = decl_generic_params(x_ext).size()
            if ne > 0 && ext_args->size() != ne {
                self._ice(
                    Speller::at(w),
                    "EmitWitness: a generic extension's member as a witness with no extension arguments on its row; ConformanceChecking records them",
                )
            }

            if ne > 0 {
                targs = self._spell->args_of(*ext_args, w)
                if own.size() > 0 {
                    targs = targs[0..targs.size() - 1] + ", " + own + ">" // after the extension's.
                }
            }

            var all = if (m->is_method()) => (self._view_receiver(m, view, fa)) else => ""
            if args.size() > 0 {
                all += (if (all.size() > 0) => (", ") else => "") + args
            }

            return self._spell->qual_name(w) + targs + "(" + all + ")"
        }

        // A generic requirement's member is a template-id through a receiver
        // whose type a generic row's partial specialization leaves dependent
        // (`self->template wrap<K>(k)` for `Tag<N>`): without the keyword
        // clang reads the `<` as less-than.
        var tkw = if (targs.size() > 0 && dep) => ("template ") else => ""
        // The view's own member, called on the view built over the array.
        if fa != &null && view.size() > 0 && m->is_method() {
            var st = if (m->is_operator) => (LowerTargets::witness_receiver_name())
                     else => "*" + LowerTargets::witness_receiver_name()
            return self._spell->array_view_over(view, st, unwrap!(fa)) + "." + tkw + self._spell->leaf(
                w,
            ) + targs + "(" + args + ")"
        }

        return self._member_call(
            m,
            x,
            LowerTargets::witness_receiver_name(),
            tkw + self._spell->leaf(w) + targs,
        )
    }

    /// Requirement `m` is declared by lang item `k`'s interface: the Hash
    /// lang item's `hash` and the Copyable lang item's `copy` are the named
    /// requirements whose native form _target spells.
    priv fn _is_lang_slot(self, m: *FunctionDecl, k: WellKnownType) -> bool {
        if m->is_operator || m->semantic_dc == &null {
            return false
        }

        var *gs = unwrap!(self._cg->tu)->global_scope
        if is_null_addr(gs) {
            return false
        }

        var *hd?    = gs->well_known()->get(k)
        var *owner? = (unwrap!(m->semantic_dc))->owner_decl()
        return hd != &null && owner != &null && Speller::rep(owner) == Speller::rep(hd)
    }

    /// `m` on `row` is met element-wise: a tuple conformer, `m` Eq's `op ==`
    /// or the Hash lang item's `hash` (ConformanceChecking::_is_tuple_slot).
    /// Any other requirement a tuple meets with itself (Copyable's `copy`,
    /// through its copy constructor) keeps its own spelling.
    priv fn _tuple_slot(self, row: *ConformanceRow, m: *FunctionDecl) -> bool {
        if tuple_decl_of(row->conformer) == &null {
            return false
        }

        if m->is_operator {
            return OperatorFacts::op_kind(m) == TokenKind::OpEqualEqual
        }

        return self._is_lang_slot(m, WellKnownType::Hash)
    }

    /// What `row`'s forwarder for `m` is declared, so that a comparison
    /// through a bound evaluates in an eval fn exactly where
    /// ConformanceChecking::_check_eval_op takes it, and an `eval(maybe)`
    /// requirement wherever its witness does: `consteval` over an eval
    /// witness `w` (an ordinary function cannot call one), `constexpr` over
    /// a C++ constexpr member, a builtin's own comparison and a tuple's of
    /// those, and for an `eval(maybe)` `m` over a constexpr body and any
    /// builtin operator. Nothing over any other: a constexpr function that can
    /// never be constant is an error under --cxx-std=c++20. Two forms never
    /// are, whatever `w` is: a member called on a slice view, whose
    /// constructor is not constexpr, and a smaller panic set's result
    /// `widens` to `m`'s, a bit cast of a union. Nor does an `eval(maybe)`
    /// one wait for its body (_waits_for_body): made a template it could not be
    /// named as a value where nothing gives the type
    priv fn _forwarder_eval(self,
                            row:    *ConformanceRow,
                            m:      *FunctionDecl,
                            w:      *FunctionDecl,
                            widens: bool) -> string {
        if !decl_is_requirement(w) && w->is_eval() {
            return "consteval "
        }

        var maybe = m->is_eval_maybe()
        if !maybe && (!m->is_operator || !OperatorFacts::compares(OperatorFacts::op_kind(m))) {
            return ""
        }

        var ce = w->ffi_constexpr
        if decl_is_requirement(w) {
            ce = if (self._tuple_slot(row, m)) => (self._tuple_constexpr(
                     row,
                     m,
                     0,
                 ))
                 else => maybe || OperatorFacts::compares_builtin(row->conformer)
        } else if maybe {
            ce = (ce || w->is_constexpr())
                && !self._through_view(row, w)
                && !(widens && w->panic_result != &null)
                && !self._waits_for_body(row, m, w)
        }

        return if (ce) => ("constexpr ") else => ""
    }

    /// `row`'s forwarder for `m` is written ahead of the body it calls, a
    /// template's, which C++ instantiates only where it has seen the
    /// definition: named in a full specialization it would stay undefined, so a
    /// consteval forwarder is made a template, instantiated by the constant
    /// expression that calls it. A generic row's partial specialization and
    /// a generic requirement's member are templates already.
    priv fn _waits_for_body(self,
                            row: *ConformanceRow,
                            m:   *FunctionDecl,
                            w:   *FunctionDecl) -> bool {
        return !decl_is_requirement(w)
            && fn_body_is_template(w)
            && !EmitWitness::is_generic_row(row)
            && m->generic_params.size() == 0
    }

    /// Tuple `row`'s `op ==` `m` is constant: every element is compared in
    /// place (ConformanceRow::in_place) or is a tuple whose own `op ==` is.
    priv fn _tuple_constexpr(self, row: *ConformanceRow, m: *FunctionDecl, depth: u32) -> bool {
        var *rt? = dyn_cast_if_present<RecordType>(canon_unqual(row->conformer))
        if rt == &null || depth > 64 {
            return false
        }

        for var i: usize = 0; i < rt->args.size(); ++i {
            if row->in_place(rt->args[i], m) {
                continue
            }

            var nested = false
            for var k: usize = 0; k < row->bound_rows.size(); ++k {
                var *br = row->bound_rows[k]
                if canon_unqual(br->conformer) == canon_unqual(rt->args[i])
                    && tuple_decl_of(br->conformer) != &null {
                    nested = self._tuple_constexpr(br, m, depth + 1)
                }
            }

            if !nested {
                return false
            }
        }

        return true
    }

    /// The constraint under which builtin operator requirement `m` is
    /// met by `self_s`'s own operator, or "" (not an operator a builtin
    /// can have). The operand is the requirement's single parameter.
    priv fn _native_gate(self, m: *FunctionDecl, const self_s: string) -> string {
        if !m->is_operator || !m->is_method() || m->op_token.size() != 1 {
            return ""
        }

        if self._own_args(m).size() > 0 || Speller::op_is_postfix(m) {
            return ""
        }

        // The requirement's own shape, as Sema matches it: every operand
        // Self, and Self back from all but a comparison and an assignment.
        for var i: usize = 0; i < m->params.size(); ++i {
            var *p = m->params[i]
            if !is_null_addr(p) && !p->is_self && !self._self_typed(m, p->type_) {
                return ""
            }
        }

        var k = OperatorFacts::single_kind(m)
        if !OperatorFacts::is_compound(k)
            && !OperatorFacts::compares(k)
            && !self._self_typed(m, m->return_type) {
            return ""
        }

        var two = self._cg->tu != &null
            && !is_null_addr(unwrap!(self._cg->tu)->global_scope)
            && unwrap!(self._cg->tu)->global_scope->well_known()->two_word()
        var g = WrapForms::witness_gate(k, OperatorFacts::arity(m), self_s, two)
        if g.size() == 0 {
            return ""
        }

        return "(" + g + ")"
    }

    /// `t` is requirement `m`'s `Self`: its interface's own record
    /// (TypeResolve::_self_record), as Speller spells it.
    priv fn _self_typed(self, m: *FunctionDecl, t: *Type?) -> bool {
        if t == &null || m->semantic_dc == &null {
            return false
        }

        var *c? = canon_unqual(
            if (t->canonical != &null) => (t->canonical) else => t,
        )

        if c == &null || !isa<RecordType>(c) || cast<RecordType>(c)->decl == &null {
            return false
        }

        var *owner? = (unwrap!(m->semantic_dc))->owner_decl()
        return owner != &null
            && Speller::rep(
                decl_pattern(Speller::rep(cast<RecordType>(c)->decl)),
            ) == Speller::rep(owner)
    }

    /// `::__kairo_pcall<R>([&]() { return `: a call that may return less than
    /// the panic result `ret` (a smaller set's, a plain value) as `ret`. The
    /// caller closes it with `; })`.
    priv fn _panic_as(self, const ret: string) -> string {
        var nx = if (self._cg->opts.unwind) => ("") else => " noexcept"
        return "::" + LowerTargets::panic_call_as() + "<" + ret + ">([&]()" + nx + " { return "
    }

    /// `decl { return <the builtin operator>; }` for operator requirement
    /// `m`, its receiver and operand as the member declares them. The
    /// operator never panics: a panicking `m` returns its value as Ok.
    priv fn _native_member(self,
                           m:            *FunctionDecl,
                           const decl:   string,
                           subst:        *InstanceEntry?,
                           const self_s: string) {
        var at     = Speller::at(m)
        var panics = m->panic_result != &null
        self._cg->out()->spell(
            at,
            decl.copy() + " { return " + (if (panics) => (self._panic_as(
                                              self._member_ret(m, subst, self_s),
                                          ))
                                          else => ""),
        )

        WrapForms::witness_op(
            self._cg->out(),
            at,
            OperatorFacts::single_kind(m),
            OperatorFacts::arity(m),
            LowerTargets::witness_receiver_name(),
            self._forward(m),
            self._member_ret(m, subst, self_s, panics),
        )

        self._cg->out()->spell(at, if (panics) => ("; }); }") else => "; }")
    }

    /// The call of member `name` (already carrying any `template` keyword
    /// and arguments) through receiver `recv`, or through `self_s` for a
    /// static: `self->m(...)`, `self.operator==(...)`, `S::make(...)`.
    priv fn _member_call(self,
                         m:            *FunctionDecl,
                         const self_s: string,
                         const recv:   string,
                         const name:   string) -> string {
        var args = self._forward(m)
        if !m->is_method() {
            return self_s.copy() + "::" + name + "(" + args + ")"
        }

        if m->is_operator {
            return recv.copy() + "." + name + "(" + args + ")"
        }

        return recv.copy() + "->" + name + "(" + args + ")"
    }

    /// `U, V`: a generic requirement's own parameters as arguments, without
    /// the angle brackets, or "".
    priv fn _own_args(self, m: *FunctionDecl) -> string {
        var fid = Speller::fid_of(m)
        var s   = ""
        for var i: usize = 0; i < m->generic_params.size(); ++i {
            if i > 0 {
                s += ", "
            }

            s += self._spell->tok_name(m->generic_params[i]->name, fid)
            if m->generic_params[i]->is_pack {
                s += "..."
            }
        }

        return s
    }

    /// # pieces

    /// `static R name(RECV self, P p, ...)` for requirement `m` with Self
    /// spelled `self_s`. `eval_` goes ahead of the result (_forwarder_eval),
    /// and `late` makes the member a template (_waits_for_body).
    ///
    /// Before C++23 a constexpr function whose result or by-value parameter is
    /// not a literal type is an error, but for a dependent type, whose instance
    /// is then an ordinary function. So for that text, and for a header whose
    /// reader is not known, an `eval(maybe)` requirement's member is constexpr
    /// only where every such type is literal or dependent as it is spelled
    /// (_literal_as_spelled). `within` is the Self the enclosing template
    /// leaves dependent, "" in a full specialization
    priv fn _member_decl(self,
                         m:            *FunctionDecl,
                         subst:        *InstanceEntry?,
                         const self_s: string,
                         const eval_:  string = "",
                         late:         bool   = false,
                         late_ret:     bool   = false,
                         const within: string = "") -> string {
        var *saved_i? = self._spell->self_iface
        var saved_s   = self._spell->self_spelling.copy()
        self._self_as(m, self_s)
        var asks = m->is_eval_maybe() && eval_ == "constexpr " && !self._cg->opts.cxx23
        var ev = eval_.copy()
        var ps = ""
        if m->is_method() {
            ps = self._receiver(m, self_s) + " " + LowerTargets::witness_receiver_name()
        }

        for var i: usize = 0; i < m->params.size(); ++i {
            var *p = m->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            if ps.size() > 0 {
                ps += ", "
            }

            if asks
                && !self._literal_as_spelled(
                    m,
                    self._spell->param_decl(p, "", subst, &null, m),
                    within,
                ) {
                ev = ""
            }

            ps += self._spell->param_decl(p, self._pname(m, p), subst, &null, m)
        }

        if Speller::op_is_postfix(m) {
            ps += ", int " + LowerTargets::witness_postfix()
        }

        // The requirement's convention is the thunk's own, so a call through
        // the bound reaches the conformer with no extra hop of another one.
        // Its head is spelled over the row's interface arguments, as its
        // parameters and result are.
        var *saved_p? = self._spell->pred_subst
        self._spell->pred_subst = subst
        var head = self._spell->template_head(m)
        self._spell->pred_subst = saved_p
        if late {
            head = "template <class " + LowerTargets::wrap_tmp("T", 0) + " = void> "
        }

        var ret = self._ret(m, subst)
        if asks && ret != "void" && !self._literal_as_spelled(m, ret, within) {
            ev = ""
        }

        if late_ret && ret != "void" {
            ret = f"{LowerTargets::clang_pack_element()}<0 * __is_const({self_s}), {ret}>"
        }

        var s = head + "static " + ev + Speller::call_conv_attr(
            m->call_conv,
        ) + ret + " " + self._spell->witness_member_name(m) + "(" + ps
        s += ")"
        // A Kairo frame, noexcept as the conformer's own function is: a
        // static thunk's address goes into an `unsafe fn` (ScopeFrame's
        // A::alloc), which an optimized build calls as noexcept.
        if !self._cg->opts.unwind {
            s += " noexcept"
        }

        self._spell->self_iface    = saved_i
        self._spell->self_spelling = saved_s.copy()
        return s
    }

    /// Type `ty` of `m`'s signature, as spelled, is literal (a reference, a
    /// pointer, bool or a number of C++'s) or names a template parameter:
    /// `within`, or one of `m`'s own
    priv fn _literal_as_spelled(self,
                                m:            *FunctionDecl,
                                const ty:     string,
                                const within: string) -> bool {
        if ty.ends_with("&") || ty.ends_with("*") || EmitWitness::_names(ty, within) {
            return true
        }

        for var i: usize = 0; i < m->generic_params.size(); ++i {
            var g = self._spell->tok_name(
                m->generic_params[i]->name,
                Speller::fid_of(m),
            )

            if EmitWitness::_names(ty, g) {
                return true
            }
        }

        // builtin_for_cxx takes the name clang prints, with no `signed`
        var worded = ty.starts_with("signed ") && ty != "signed char"
        var b = builtin_for_cxx(
            if (worded) => (ty[7..].copy()) else => ty.copy(),
            "",
            "",
        )

        if b == BuiltinKind::COUNT {
            return false
        }

        var *bi = builtin_info(b)
        return b == BuiltinKind::Bool || bi->is_integer() || bi->is_backend_float()
    }

    /// `ty` names `name`, not a declaration of that name in some namespace
    priv static fn _names(const ty: string, const name: string) -> bool {
        var at = find_word(ty, name, 0)
        while at != usize::MAX {
            if at == 0 || ty.data()[at - 1] != (':' as u8) {
                return true
            }

            at = find_word(ty, name, at + 1)
        }

        return false
    }

    /// Every argument after the receiver, as its own declared type.
    /// The Hasher parameter of the Hash lang item's `hash` requirement
    /// `m`, when the library's takes one (the two-word library), or null.
    priv fn _hasher_param(self, m: *FunctionDecl) -> *ParamDecl? {
        for var i: usize = 0; i < m->params.size(); ++i {
            var *p = m->params[i]
            if !is_null_addr(p) && !p->is_self {
                return p
            }
        }

        return &null
    }

    /// The `hash` requirement of the Hash interface `iface`, or null.
    priv fn _hash_requirement(self, iface: *Decl?) -> *FunctionDecl? {
        var *id? = dyn_cast_if_present<InterfaceDecl>(iface)
        if id == &null {
            return &null
        }

        var ms = self.members(id)
        for var i: usize = 0; i < ms.size(); ++i {
            if ms[i] != &null
                && !unwrap!(ms[i])->is_operator
                && decl_name(unwrap!(ms[i])) == LowerTargets::cxx_std_hash_leaf() {
                return ms[i]
            }
        }

        return &null
    }

    /// Every argument after the receiver, forwarded. With `view` (an array
    /// conformer met by its slice view's member), a `Self` argument is that
    /// view built over the array, as the member's parameter is the view.
    priv fn _forward(self,
                     m:          *FunctionDecl,
                     const view: string           = "",
                     fa:         *FixedArrayType? = null) -> string {
        var s = ""
        for var i: usize = 0; i < m->params.size(); ++i {
            var *p = m->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            if s.size() > 0 {
                s += ", "
            }

            var nm = self._pname(m, p)
            if fa != &null && view.size() > 0 && self._self_typed(m, p->type_) {
                s += self._spell->array_view_over(view, nm, unwrap!(fa))
                continue
            }

            s += "static_cast<decltype(" + nm + ")&&>(" + nm + ")"
        }

        if Speller::op_is_postfix(m) {
            s += (if (s.size() > 0) => (", ") else => "") + LowerTargets::witness_postfix()
        }

        return s
    }

    /// The receiver a specialization member passes on: its own, or with
    /// `view`, the view built over the array it names. An operator takes
    /// its receiver by reference, any other member by pointer, which points
    /// at the view living to the end of the call's full-expression.
    priv fn _view_receiver(self,
                           m:          *FunctionDecl,
                           const view: string,
                           fa:         *FixedArrayType?) -> string {
        var r = LowerTargets::witness_receiver_name()
        if fa == &null || view.size() == 0 {
            return r
        }

        if m->is_operator {
            return self._spell->array_view_over(view, r, unwrap!(fa))
        }

        return LowerTargets::address_of(
            "static_cast<" + view + " const&>(" + self._spell->array_view_over(
                view,
                "*" + r,
                unwrap!(fa),
            ) + ")",
        )
    }

    /// Witness `w` of `row` is a member of the slice view an array conformer
    /// is met through (ConformanceRow::view), its own or an extension's, not
    /// of the array.
    priv fn _through_view(self, row: *ConformanceRow, w: *FunctionDecl) -> bool {
        var *v? = dyn_cast_if_present<RecordType>(canon_unqual(row->view))
        if v == &null {
            return false
        }

        var home: *Decl? = null
        var *xd?         = decl_extension_of(w)
        if xd != &null {
            if unwrap!(xd)->target == &null {
                return false
            }

            var *t? = dyn_cast_if_present<RecordType>(
                canon_unqual(unwrap!(unwrap!(xd)->target)->canonical),
            )

            home = if (t != &null) => (t->decl) else => &null
        } else if w->semantic_dc != &null {
            home = (unwrap!(w->semantic_dc))->owner_decl()
        }

        return home != &null
            && Speller::rep(decl_pattern(Speller::rep(home))) == Speller::rep(
                decl_pattern(Speller::rep(v->decl)),
            )
    }

    /// `[const ]S*`, or `[const ]S&` for an operator (Speller::ext_receiver's rule).
    priv fn _receiver(self, m: *FunctionDecl, const self_s: string) -> string {
        var s = if (m->is_const()) => ("const ") else => ""
        return s + self_s + (if (m->is_operator) => ("&") else => "*")
    }

    /// `auto (S::*)(P...) const -> R` for `m` with Self spelled `me`, S
    /// being `owner`; `auto (*)(P...) -> R` when `owner` is empty (a
    /// static member).
    priv fn _pointer_to_member(self,
                               m:           *FunctionDecl,
                               subst:       *InstanceEntry?,
                               const me:    string,
                               const owner: string) -> string {
        // The return type goes TRAILING: spliced in front of the declarator,
        // a return spelled with parentheses of its own split at the wrong
        // one: `-> usize` is `decltype(sizeof(0))`, and cutting at the
        // first `(` made `decltype(*)(sizeof(0))()`, and a return
        // that is itself a function pointer has no prefix form at all.
        var star = if (owner.size() == 0) => ("(*)") else => "(" + owner + "::*)"
        // The requirement's calling convention is part of the member's type;
        // clang takes it leading the whole type-id.
        return Speller::call_conv_attr(m->call_conv) + "auto " + star + self._member_params(
            m,
            subst,
            me,
        ) + " -> " + self._member_ret(m, subst, me)
    }

    priv fn _ret(self, m: *FunctionDecl, subst: *InstanceEntry?) -> string {
        // PanicLowering's result (Compiler/Spec/Panic.md#paniclowering), at a specialization's
        // arguments: a generic interface's set may name its parameters.
        if m->panic_result != &null {
            return self._spell->_type(m->panic_result, subst)
        }

        if m->is_noreturn || m->return_type == &null {
            return "void"
        }

        return self._spell->return_spelling(m, subst)
    }

    /// A requirement may leave a parameter unnamed; the member forwards
    /// it, so it gets a name of its own.
    priv fn _pname(self, m: *FunctionDecl, p: *ParamDecl) -> string {
        var k: usize = 0
        while k < m->params.size() && m->params[k] != p {
            ++k
        }

        var named = p->name.imm != u32::MAX
        return LowerTargets::witness_param(
            if (named) => (self._spell->tok_name(p->name, Speller::fid_of(m))) else => "",
            named,
            p->index as usize,
            k,
        )
    }

    /// Spell the bare Self of `m`'s interface as `self_s` until restored.
    priv fn _self_as(self, m: *FunctionDecl, const self_s: string) {
        var *dc?    = m->semantic_dc
        var *owner? = if (dc != &null) => (dc->owner_decl()) else => &null
        self._spell->self_iface = if (owner != &null) => (Speller::rep(owner)) else => &null
        self._spell->self_spelling = self_s.copy()
    }

    /// `template <class __kairo_Self, class T>`: Self, then the interface's own.
    /// `extra` follows the interface's own: more template parameters.
    priv fn _head(self, iface: *Decl?, const extra: string = "") -> string {
        var s   = "template <class " + LowerTargets::witness_self()
        var gps = decl_generic_params(iface)
        var fid = Speller::fid_of(iface)
        for var i: usize = 0; i < gps.size(); ++i {
            if gps[i]->is_const_param {
                self._ice(
                    Speller::at(iface),
                    "EmitWitness: an interface with a value parameter; not built",
                )
            }

            s += ", class "
            s += self._spell->tok_name(gps[i]->name, fid)
        }

        return s + extra + ">"
    }

    /// `<__kairo_Self, T>`: the primary's own parameters as arguments, Self
    /// written between `self_quals` and `self_suffix` (`const `, `[N]`).
    priv fn _self_params(self,
                         iface:             *Decl?,
                         const self_quals:  string = "",
                         const self_suffix: string = "") -> string {
        var s   = "<" + self_quals + LowerTargets::witness_self() + self_suffix
        var gps = decl_generic_params(iface)
        var fid = Speller::fid_of(iface)
        for var i: usize = 0; i < gps.size(); ++i {
            s += ", " + self._spell->tok_name(gps[i]->name, fid)
        }

        return s + ">"
    }

    priv fn _leaf_witness(self, iface: *Decl?) -> string {
        return self._spell->leaf(iface) + LowerTargets::witness_suffix()
    }

    priv fn _leaf_concept(self, iface: *Decl?) -> string {
        return self._spell->leaf(iface) + LowerTargets::concept_suffix()
    }

    /// A GENERIC row (§7b.3): a declared conformance whose conformer is
    /// over the declaring decl's own parameters (`extend <E> Wrap<E> impl
    /// I`), one partial specialization for every `Wrap<X>`.
    static fn is_generic_row(row: *ConformanceRow) -> bool {
        return row->declared != &null && row->conformer != &null && unwrap!(row->conformer)->is_dependent()
    }

    /// `template <> `, or for a generic row its declaring decl's head,
    /// `template <class E> `, interface bounds included: a conditional
    /// conformance's partial specialization matches only the arguments that
    /// meet them, and every other `Wrap<X>` gets the primary.
    priv fn _spec_head(self, row: *ConformanceRow) -> string {
        if !EmitWitness::is_generic_row(row) {
            return "template <> "
        }

        var h = self._spell->template_head(Speller::rep(row->declared))
        if h.size() == 0 {
            self._ice(
                Speller::at(unwrap!(row->declared)),
                "EmitWitness: a generic row whose declaring decl has no template parameters",
            )
        }

        return h
    }

    /// _iface_subst, or for a DEPENDENT instance (a generic row's
    /// `Container<E>`, which has no registry entry) _dep_subst: its
    /// arguments are the row's own parameters, spelled by name.
    fn _subst_of(self, iface: *Type?) -> *InstanceEntry? {
        if iface == &null || !isa_and_present<RecordType>(canon_unqual(iface)) {
            return &null
        }

        var *r = cast<RecordType>(unwrap!(canon_unqual(iface)))
        if !r->is_dependent() {
            return self._iface_subst(r)
        }

        var *sd? = Speller::rep(decl_pattern(Speller::rep(r->decl)))
        if decl_generic_params(sd).size() == 0 {
            return &null
        }

        return self._dep_subst(sd, r)
    }

    /// The registry entry an interface instance's arguments come from, so a
    /// specialization of `Container<i32>` spells its `T` as `signed int`.
    priv fn _iface_subst(self, iface: *Type?) -> *InstanceEntry? {
        if iface == &null || !isa<RecordType>(iface) {
            return &null
        }

        var *d? = cast<RecordType>(iface)->decl
        if !decl_is_instance(d) {
            return &null
        }

        return unwrap!(self._cg->instances)->entry_of(d)
    }

    /// The substitution a requirement inherited through dependent instance
    /// `src` of interface `sd` is spelled through: sd's parameters bound
    /// to src's arguments, which are written in the composing interface's
    /// parameters. Speller spells a substituted argument with no further
    /// substitution, so `T` comes out as the composing interface's own name.
    priv fn _dep_subst(self, sd: *Decl?, src: *RecordType) -> *InstanceEntry {
        var *key = src
        for var i: usize = 0; i < self._dep_src.size(); ++i {
            if self._dep_src[i] == key {
                return self._dep_ent[i]
            }
        }

        var unsafe *e = self._dep_arena.Allocate(1)
        __builtin_construct_at<InstanceEntry>(unsafe (e as unsafe *u8))
        e->primary = sd
        for var i: usize = 0; i < src->args.size(); ++i {
            e->args.push(src->args[i])
        }

        self._dep_src.push(key)
        var *made = unsafe (e as *InstanceEntry)
        self._dep_ent.push(made)
        return made
    }

    priv fn _at(self, p: *WitnessPiece) -> SourceRange {
        return Speller::at(p->iface)
    }
}
